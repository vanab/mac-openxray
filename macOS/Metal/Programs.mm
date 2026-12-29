#include "Backend.h"

namespace xrmetal
{
namespace
{
// A uniform location may be incremented to address a row of a bone,
// grass or tree array. Keep each field's elements contiguous.
constexpr int block = 4097;
}

void Driver::compile(Shader& shader)
{
    @autoreleasepool
    {
        try
        {
            auto it = functions.find(shader.source);
            if (it != functions.end())
            {
                shader.fn = it->second;
                return;
            }
            auto fn = std::make_shared<Function>();
            fn->meta = translate(shader.source, shader.vertex);
            NSError* error = nil;
            auto library = [device newLibraryWithSource:[NSString stringWithUTF8String:fn->meta.source.c_str()]
                options:nil error:&error];
            if (!library)
            {
                shader.error = fn->meta.name + ": " + error.localizedDescription.UTF8String;
                return;
            }
            fn->code = [library newFunctionWithName:@"main0"];
            if (!fn->code) fail("Missing MSL entry point", fn->meta.name.c_str());
            if (fn->meta.usesSunBounds) sun.prepare(device);
            if (fn->meta.surface != Surface::triangle)
            {
                fn->patch = [library newFunctionWithName:@"xrPatch"];
                if (!fn->patch) fail("Missing patch entry point", fn->meta.name.c_str());
                for (const auto& u : fn->meta.uniforms)
                    if (u.name == "m_WV" && u.type == GL_FLOAT_MAT4x3)
                        fn->worldViewOffset = int(u.offset);
            }
            fn->meta.source.clear();
            fn->meta.source.shrink_to_fit();
            functions.emplace(shader.source, fn);
            shader.fn = std::move(fn);
        }
        catch (const std::exception& e) { shader.error = e.what(); }
    }
}

void Program::attach(const Shader& shader)
{
    fn = shader.fn;
    if (!fn) return;
    constants.resize(fn->meta.bytes);
    trees = {};
    for (const auto& field : fn->meta.uniforms)
    {
        if (field.count >= block) fail("Material array is too large", field.name.c_str());
        if (field.texture >= 0) ++imageCount;
        if (shader.vertex && field.type == GL_FLOAT_VEC4 && field.stride == 16 &&
            size_t(field.offset) + 16 * field.count <= constants.size())
        {
            // MacShadowBatches supplies seven rows per lit tree. In the depth
            // pass instance zero uses m_xform and only the other 63 use rows.
            if (field.name == "mac_tree_lit" && field.count == 32 * 7 && fn->meta.name.rfind("deffer_tree_", 0) == 0)
                trees = { field.offset + 16 * field.count, 16 * 7, 32 };
            if (field.name == "mac_tree_rows" && field.count == 63 * 3 && fn->meta.name.rfind("shadow_direct_tree", 0) == 0)
                trees = { field.offset + 16 * field.count, 16 * 3, 64 };
        }
    }
    units.resize(imageCount);
}

GLint Program::location(const char* name) const
{
    std::string_view target(name);
    const auto bracket = target.find('[');
    int element = 0;
    if (bracket != std::string_view::npos)
    {
        element = std::atoi(name + bracket + 1);
        target = target.substr(0, bracket);
    }
    for (size_t i = 0; i < fn->meta.uniforms.size(); ++i)
        if (const auto& u = fn->meta.uniforms[i]; u.name == target && unsigned(element) < u.count)
            return int(i) * block + element;
    return -1;
}

void Program::set(GLint loc, int count, int rows, int columns, bool transpose, const float* values)
{
    if (loc < 0 || !count) return;
    const uint32_t index = loc / block, first = loc % block;
    const auto& u = fn->meta.uniforms.at(index);
    if (u.texture >= 0)
    {
        std::memcpy(&units.at(index), values, sizeof(uint32_t));
        return;
    }
    if (first >= u.count) return;
    count = std::min(count, int(u.count - first));
    const size_t offset = u.offset + first * u.stride;
    const size_t bytes = (columns == 1 ? rows * 4 : (columns - 1) * 16 + rows * 4);
    if (offset + (count-1) * u.stride + bytes > constants.size())
        fail("Constant upload out of range", u.name.c_str());
    auto* dst = constants.data() + offset;
    if (columns == 1 && (count == 1 || u.stride == bytes))
        std::memcpy(dst, values, count * bytes);
    else
        for (int i = 0; i < count; ++i)
        {
            for (int c = 0; c < columns; ++c)
            {
                if (transpose)
                    for (int r = 0; r < rows; ++r)
                        std::memcpy(dst + c*16 + r*4, values + r*columns + c, 4);
                else
                    std::memcpy(dst + c*16, values + c*rows, rows*4);
            }
            dst += u.stride;
            values += rows * columns;
        }
    generation = 0;
}

void Driver::allocateUpload(size_t count, __strong Buffer& page, size_t& offset)
{
    auto& ring = uploads[frame % uploads.size()];
    constexpr size_t capacity = 4 * 1024 * 1024;
    if (count > capacity) fail("Metal upload exceeds page");
    const size_t bytes = (count + 255) & ~size_t(255);
    if (ring.position + bytes > capacity)
    {
        ++ring.page;
        ring.position = 0;
    }
    if (ring.page == ring.pages.size())
        ring.pages.push_back([device newBufferWithLength:capacity options:shared]);
    page = ring.pages[ring.page];
    if (!page) fail("Metal upload buffer allocation");
    offset = ring.position;
    ring.position += bytes;
}

void Driver::uploadConstants(Program& p, size_t instances)
{
    allocateUpload(p.constants.size(), p.page, p.offset);
    auto* dst = static_cast<uint8_t*>(p.page.contents) + p.offset;
    const auto* src = p.constants.data();
    auto& trees = p.trees;
    const size_t unused = instances && instances < trees.capacity ? (trees.capacity - instances) * trees.stride : 0;
    if (unused >= 128)
    {
        // Keep the entire GPU allocation and every field following the array.
        // The CPU copy remains complete for later draws with more instances.
        std::memcpy(dst, src, trees.end - unused);
        std::memcpy(dst + trees.end, src + trees.end, p.constants.size() - trees.end);
        trees.resident = instances;
    }
    else
    {
        std::memcpy(dst, src, p.constants.size());
        trees.resident = SIZE_MAX;
    }
    p.generation = frame;
}

void setAoOffsets(const float* offsets, unsigned count)
{
    if (!offsets || count != aoFloatCount) fail("Invalid SSAO offset table");
    hw->aoOffsets = [hw->device newBufferWithBytes:offsets length:count * sizeof(float) options:shared];
    if (!hw->aoOffsets) fail("SSAO buffer allocation");
}

void Driver::bind(Program& p, bool vertex, size_t instances)
{
    auto& bound = vertex ? encoded.vertex : encoded.fragment;
    if (!p.constants.empty())
    {
        if (p.generation != frame || instances > p.trees.resident) uploadConstants(p, instances);
        if (bound.constants != (__bridge const void*)p.page)
        {
            bound.constants = (__bridge const void*)p.page;
            if (vertex) [encoder setVertexBuffer:p.page offset:p.offset atIndex:0];
            else [encoder setFragmentBuffer:p.page offset:p.offset atIndex:0];
        }
        else if (bound.offset != p.offset)
        {
            if (vertex) [encoder setVertexBufferOffset:p.offset atIndex:0];
            else [encoder setFragmentBufferOffset:p.offset atIndex:0];
        }
        bound.offset = p.offset;
    }
    if (p.fn->meta.usesAoOffsets)
    {
        if (!aoOffsets) fail("Missing SSAO offset table");
        [encoder setFragmentBuffer:aoOffsets offset:0 atIndex:aoBufferIndex];
    }
    for (size_t i = 0; i < p.imageCount; ++i)
    {
        const auto& u = p.fn->meta.uniforms[i];
        auto& unit = units.at(p.units[i]);
        const auto index = unit.binding(u.type);
        auto& t = textures[index];
        t.used = serial;
        const int slot = u.type == GL_SAMPLER_CUBE ? 1 : u.type == GL_SAMPLER_3D ? 2 :
            u.type == GL_SAMPLER_2D_SHADOW ? 3 : 0;
        __unsafe_unretained Image image = t.image ? t.image : dummy[slot];
        if (index && index == encoded.reflectionSource) image = reflectionColor;
        if (bound.images.at(u.texture) != (__bridge const void*)image)
        {
            bound.images[u.texture] = (__bridge const void*)image;
            if (vertex) [encoder setVertexTexture:image atIndex:u.texture];
            else [encoder setFragmentTexture:image atIndex:u.texture];
        }
        if (u.sampler < 0) continue;
        auto& s = samplers[unit.sampler];
        if (!s.state) sampler(s);
        if (bound.samplers.at(u.sampler) != (__bridge const void*)s.state)
        {
            bound.samplers[u.sampler] = (__bridge const void*)s.state;
            if (vertex) [encoder setVertexSamplerState:s.state atIndex:u.sampler];
            else [encoder setFragmentSamplerState:s.state atIndex:u.sampler];
        }
    }
}
} // namespace xrmetal
