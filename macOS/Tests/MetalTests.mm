// Exercises real Metal pipelines offscreen. No SDL window or game files.
#include "Backend.h"
#include <cstdlib>
#include <fstream>
#include <iterator>
#include <pthread/qos.h>
#include <stdexcept>
#include <thread>

namespace
{
using namespace xrmetal;
using Pixel = std::array<uint8_t, 4>;
using ImageData = std::array<Pixel, 64 * 64>;

void check(bool condition, const char* label)
{
    if (!condition)
    {
        std::fprintf(stderr, "Failed: %s\n", label);
        std::exit(EXIT_FAILURE);
    }
}

void priorityTests()
{
    std::thread test([] {
        RenderPriority priority;
        check(pthread_set_qos_class_self_np(QOS_CLASS_DEFAULT, 0) == 0, "Default render thread");
        priority.update(true);
        check(qos_class_self() == QOS_CLASS_USER_INITIATED, "Focused frame submission");
        priority.update(true);
        priority.update(false);
        check(qos_class_self() == QOS_CLASS_DEFAULT, "Priority restored on focus loss");
        check(pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0) == 0, "Custom thread");
        priority.update(true);
        check(qos_class_self() == QOS_CLASS_UTILITY, "Custom priority retained");
        priority.update(false);
        check(qos_class_self() == QOS_CLASS_UTILITY, "No override on focus loss");
    });
    test.join();
}

void completionTests()
{
    Completion completion;
    check(!completion.wait(1, 0), "Nonblocking fence check");
    check(!completion.wait(1, 1000000), "Fence timeout");
    std::thread worker([&] {
        completion.signal(1);
        completion.signal(3);
        completion.signal(2);
    });
    check(completion.wait(3, 1000000000), "Command completion notification");
    worker.join();
    check(completion.wait(3, 0) && !completion.wait(4, 0), "Monotonic completion serials");
}

void treeArrayTests()
{
    Driver driver;
    driver.device = hw->device;
    auto verify = [&](bool depth, bool standard, bool vertex)
    {
        Shader shader;
        shader.vertex = vertex;
        shader.fn = std::make_shared<Function>();
        auto& meta = shader.fn->meta;
        meta.name = !standard ? "custom.vs" : depth ? "shadow_direct_tree_aref.vs_4_0" : "deffer_tree_flat.vs_4_0";
        const unsigned limit = depth ? 64 : 32, rows = depth ? 3 : 7;
        const unsigned count = depth ? 63 * 3 : 32 * 7;
        constexpr unsigned start = 752;
        const unsigned end = start + count * 16;
        meta.uniforms.push_back({ depth ? "mac_tree_rows" : "mac_tree_lit", GL_FLOAT_VEC4, start, count, 16 });
        meta.bytes = end + 144;
        Program program;
        program.attach(shader);
        std::fill(program.constants.begin(), program.constants.end(), 0xaa);
        auto& ring = driver.uploads[driver.frame % driver.uploads.size()];
        ring.position = 0;
        if (ring.pages.empty())
            ring.pages.push_back([driver.device newBufferWithLength:4*1024*1024 options:shared]);
        std::memset(ring.pages[0].contents, 0x55, 64 * 1024);
        auto draw = [&](unsigned instances)
        {
            driver.bind(program, vertex, instances);
            const auto* data = static_cast<const uint8_t*>(program.page.contents) + program.offset;
            const auto used = start + (instances - (depth ? 1 : 0)) * rows * 16;
            const bool trimmed = vertex && standard && end - used >= 128;
            for (size_t i = 0; i != program.constants.size(); ++i)
                check(data[i] == ((trimmed && used <= i && i < end) ? 0x55 : 0xaa), "Tree array and adjacent constants");
            check(std::all_of(program.constants.begin(), program.constants.end(), [](auto c) { return c == 0xaa; }),
                "Tree array preserved on CPU");
        };
        draw(1);
        const size_t first = program.offset;
        draw(1);
        check(program.offset == first, "Same tree batch can reuse the upload");
        draw(8);
        check((program.offset != first) == (vertex && standard), "A larger batch restores missing tree rows");
        draw(limit - 1);
        draw(limit);
    };
    for (bool depth : {false, true})
    {
        verify(depth, true, true);
        verify(depth, false, true);
        verify(depth, true, false);
    }
}

void streamTests(GLenum target, size_t limit)
{
    Driver driver;
    driver.device = hw->device;
    const GLuint id = driver.buffers.add();
    driver.boundBuffer(target) = id;
    auto& data = driver.buffers[id];
    constexpr GLbitfield discard = GL_MAP_WRITE_BIT | GL_MAP_INVALIDATE_BUFFER_BIT;
    driver.data(target, 1024, nullptr);
    auto first = data.storage;
    std::memset(first.contents, 0x55, first.length);
    auto copy = [hw->device newBufferWithLength:1024 options:shared];
    auto commands = [hw->queue commandBuffer];
    auto blit = [commands blitCommandEncoder];
    [blit copyFromBuffer:first sourceOffset:0 toBuffer:copy destinationOffset:0 size:1024];
    [blit endEncoding];
    data.used = 1;
    data.patches[1] = {};
    auto* mapped = driver.map(target, 0, 256, discard);
    const auto second = data.storage;
    check(second != first && !data.used && data.patches.empty(), "Fresh storage for a pending stream");
    std::memset(mapped, 0xaa, 256);
    data.used = 2;
    check(driver.map(target, 256, 64, GL_MAP_WRITE_BIT | GL_MAP_UNSYNCHRONIZED_BIT) ==
        static_cast<uint8_t*>(second.contents) + 256 && data.used == 2, "Appending retains the current stream");
    driver.map(target, 0, 512, discard);
    auto third = data.storage;
    check(third != first && third != second, "Two retired buffers in flight");

    [commands commit];
    [commands waitUntilCompleted];
    check(commands.status == MTLCommandBufferStatusCompleted, "Pending stream copy completed");
    const auto* bytes = static_cast<const uint8_t*>(copy.contents);
    check(std::all_of(bytes, bytes + 1024, [](uint8_t v) { return v == 0x55; }), "Old stream intact on GPU");
    driver.complete->signal(1);
    data.used = 3;
    driver.map(target, 0, 512, discard);
    check(data.storage == first, "A completed allocation can be used again");
    data.used = 4;
    driver.map(target, 0, 512, discard);
    check(data.storage != first && data.storage != second && data.storage != third, "Pending slots are never overwritten");
    driver.complete->signal(4);
    driver.data(target, 2048, nullptr);
    data.used = 5;
    driver.map(target, 0, 2048, discard);
    check(data.storage.length == 2048, "Recycled buffers must match the new length");
    driver.data(target, limit + 256, nullptr);
    data.used = 6;
    driver.map(target, 0, 128, discard);
    const auto& pool = target == GL_ARRAY_BUFFER ? driver.vertexPool : driver.indexPool;
    for (const auto& entry : pool.retired)
        check(entry.storage.length <= limit, "Oversized allocations bypass the pool");
}

GLuint stage(GLenum type, std::string source)
{
    auto shader = glCreateShader(type);
    const char* text = source.c_str();
    glShaderSource(shader, 1, &text, nullptr);
    glCompileShader(shader);
    GLint ok = 0;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
    check(ok, hw->shaders[shader].error.c_str());
    auto program = glCreateProgram();
    glAttachShader(program, shader);
    glDeleteShader(shader);
    return program;
}

GLuint texture(const Pixel* value)
{
    GLuint name;
    glGenTextures(1, &name);
    if (!value) markTarget(name);
    glBindTexture(GL_TEXTURE_2D, name);
    int side = value ? 1 : 64;
    glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, side, side);
    if (value)
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, value);
    return name;
}

GLuint target(GLuint* color = nullptr)
{
    GLuint fb;
    glGenFramebuffers(1, &fb);
    glBindFramebuffer(GL_FRAMEBUFFER, fb);
    const auto image = texture(nullptr);
    if (color) *color = image;
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, image, 0);
    glViewport(0, 0, 64, 64);
    return fb;
}

// Compare the indexed mesh copies with Metal instances at nonzero offsets.
// Each transformed quad covers exactly one pixel with four distinct row inputs.
void detailDrawingTests()
{
    // A mod with the same block name but a different layout must never be
    // treated as an array of tightly packed read-only transforms.
    for (const char* declaration : { "buffer XRDetailRows { vec4 rows[]; };",
             "readonly buffer XRDetailRows { vec4 rows[1]; };",
             "readonly buffer XRDetailRows { vec4 extra; vec4 rows[]; };",
             "readonly buffer XRDetailRows { vec3 rows[]; };" })
    {
        bool rejected = false;
        try
        {
            translate(std::string("#version 410\n// detail_bad.vs\nlayout(std430, set=1, binding=2) ") +
                declaration + "\nvoid main() { gl_Position = vec4(rows[0].xyz, 1); }\n", true);
        }
        catch (const std::runtime_error& error)
        {
            rejected = std::string(error.what()).find("Unexpected storage buffer") != std::string::npos;
        }
        check(rejected, "Only allow read-only vec4 storage for transforms");
    }

    struct Vertex { float pos[3]; int16_t misc[4]; };
    static_assert(sizeof(Vertex) == 20);
    constexpr unsigned batch = 192;
    GLuint vao, buffers[2], pipeline;
    glGenVertexArrays(1, &vao);
    glBindVertexArray(vao);
    glGenBuffers(2, buffers);
    std::vector<Vertex> vertices(1);
    std::vector<uint16_t> indices(1);
    for (unsigned i = 0; i < batch; ++i)
    {
        for (auto [x, y] : { std::pair{ -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } })
            vertices.push_back({{ float(x), float(y), 0.f }, {0, 0, 0, int16_t(i * 4)}});
        for (unsigned j : { 0, 1, 2, 0, 2, 3 })
            indices.push_back(uint16_t(4 * i + j));
    }
    glBindBuffer(GL_ARRAY_BUFFER, buffers[0]);
    glBufferData(GL_ARRAY_BUFFER, vertices.size() * sizeof(Vertex), vertices.data(), GL_STATIC_DRAW);
    glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, 20, nullptr);
    glVertexAttribPointer(1, 4, GL_SHORT, GL_FALSE, 20, reinterpret_cast<const void*>(12));
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, buffers[1]);
    glBufferData(GL_ELEMENT_ARRAY_BUFFER, indices.size() * 2, indices.data(), GL_STATIC_DRAW);
    glGenProgramPipelines(1, &pipeline);
    glBindProgramPipeline(pipeline);
    target();
    glDisable(GL_CULL_FACE);
    glDisable(GL_DEPTH_TEST);
    glDisable(GL_BLEND);
    glClearColor(0, 0, 0, 0);
    const auto pixel = stage(GL_FRAGMENT_SHADER, R"glsl(#version 410
// grass_check.ps
layout(location=8) in vec4 value;
layout(location=0) out vec4 SV_Target;
void main() { SV_Target = value; }
)glsl");
    auto vertex = [](const char* variant, bool table)
    {
        // Exercise the shipped indexing and storage declaration for still and moving plants.
        std::ifstream file(std::string(XRAY_GL_SHADERS "/deffer_detail_") + variant + "_flat.vs");
        const std::string source(std::istreambuf_iterator<char>{file}, {});
        auto block = [&](const char* start)
        {
            const auto first = source.find(start);
            const auto last = source.find("#endif", first);
            check(first != std::string::npos && last != std::string::npos, "Shipped detail shader");
            return source.substr(first, last - first + 6) + "\n";
        };
        std::string shader = R"glsl(#version 410
// deffer_detail_test.vs
#define XR_MAC_DETAIL_BATCH 192
#define float4 vec4
layout(location=0) in vec3 pos;
layout(location=1) in vec4 misc;
layout(location=8) out vec4 value;
struct Detail { vec4 misc; };
)glsl";
        if (!table) shader += "#undef XR_METAL_DETAIL_ROWS\n";
        shader += block("#if defined(XR_METAL_DETAIL_ROWS)");
        shader += "void main() { Detail v = Detail(misc);\n";
        shader += block("int i = int(v.misc.w);");
        shader += R"glsl(
    gl_Position = vec4((pos.xy + array[i].xy) / 64.0, 0, 1);
    value = vec4(array[i+1].x, array[i+2].y, array[i+3].z, 1);
}
)glsl";
        return stage(GL_VERTEX_SHADER, shader);
    };
    const auto ref = vertex("s", false), still = vertex("s", true), moving = vertex("w", true);
    glUseProgramStages(pipeline, GL_FRAGMENT_SHADER_BIT, pixel);
    static_assert(detailCapacity == 64 * 64);
    std::vector<float> rows(detailCapacity * 16);
    for (unsigned i = 0; i < detailCapacity; ++i)
    {
        auto* p = rows.data() + i * 16;
        p[0] = 2.f * (i % 64) - 63;
        p[1] = 2.f * (i / 64) - 63;
        p[4] = float(i % 251) / 250;
        p[9] = float((i / 9) % 247) / 246;
        p[14] = float((i * 13) % 227) / 226;
    }
    auto sample = [&](unsigned count, GLuint program, unsigned geometry)
    {
        glClear(GL_COLOR_BUFFER_BIT);
        const bool useTable = program != ref;
        glUseProgramStages(pipeline, GL_VERTEX_SHADER_BIT, program);
        check(hasDetailRows() == useTable, "Detail storage reflection");
        if (useTable)
        {
            const auto calls = drawDetails(1, 1, 6, count, rows.data(), geometry);
            const unsigned expected = !count ? 0 : count > geometry && count % detailGroupSize ? 2 : 1;
            check(calls == expected, "Count both full groups and the final short draw");
        }
        else
            for (unsigned i = 0; i < count; i += batch)
            {
                const auto n = std::min(count - i, batch);
                glProgramUniform4fv(ref, glGetUniformLocation(ref, "array"), 4 * n, &rows[i * 16]);
                glDrawElementsBaseVertex(GL_TRIANGLES, 6 * n, GL_UNSIGNED_SHORT, reinterpret_cast<const void*>(2), 1);
            }
        ImageData image{};
        glReadPixels(0, 0, 64, 64, GL_RGBA, GL_UNSIGNED_BYTE, image.data());
        return image;
    };
    for (unsigned count : { 0, 1, 31, 32, 33, 61, 190, 191, 192, 193, 237, 384, 385, 1024, 4095, 4096 })
    {
        const auto expected = sample(count, ref, batch);
        check(std::count_if(expected.begin(), expected.end(), [](const Pixel& p) { return p[3] == 255; }) == count,
            "Reference vegetation coverage");
        check(expected == sample(count, still, batch), "Still plants and indexed copies agree");
        check(expected == sample(count, moving, 61), "Wind shader and indexed copies agree");
        if (count && count < detailGroupSize)
            check(expected == sample(count, still, count), "Mesh below a full group");
    }
}

// Compare the engine's static batch path with individual indexed draws.
// Different bases, nonzero offsets and overlapping geometry expose accidental
// reordering. Zero-size draws and a clipped batch must not write any pixels.
void staticBatchTests()
{
    GLuint vao, buffers[2], pipeline;
    glGenVertexArrays(1, &vao);
    glBindVertexArray(vao);
    glGenBuffers(2, buffers);
    glGenProgramPipelines(1, &pipeline);
    glBindProgramPipeline(pipeline);
    glUseProgramStages(pipeline, GL_VERTEX_SHADER_BIT, stage(GL_VERTEX_SHADER, R"glsl(#version 410
// batch.vs
layout(location=0) in vec2 pos;
layout(location=1) in vec2 shade;
layout(location=8) out vec2 tint;
void main() { gl_Position = vec4(pos, 0, 1); tint = shade; }
)glsl"));
    glUseProgramStages(pipeline, GL_FRAGMENT_SHADER_BIT, stage(GL_FRAGMENT_SHADER, R"glsl(#version 410
// batch.ps
layout(location=8) in vec2 tint;
layout(location=0) out vec4 SV_Target;
void main() { SV_Target = vec4(tint, .125, 1); }
)glsl"));
    constexpr unsigned size = 128;
    std::array<GLint, size> base;
    std::array<GLsizei, size> count;
    std::array<const void*, size> ptr;
    std::vector<std::array<float, 4>> vertices(1);
    std::vector<uint16_t> indices;
    for (unsigned i = 0; i < size; ++i)
    {
        const auto j = i * 57 % size;
        base[i] = 4 * j + 1;
        count[i] = i % 3 ? 6 : 3;
        ptr[i] = reinterpret_cast<const void*>(sizeof(uint16_t) * (7 * (size - i - 1) + 1));
        for (auto [x, y] : { std::pair{ 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, 1 } })
            vertices.push_back({ (int(i % 16) - 8 + x * 1.25f) / 8, (int(i / 16) - 4 + y * 1.25f) / 4,
                i / 128.f, (i * 13 % 107) / 108.f });
        if (i % 2)
            indices.insert(indices.end(), { 0, 1, 2, 3, 3, 0, 1 });
        else
            indices.insert(indices.end(), { 0, 0, 1, 2, 2, 3, 0 });
    }
    glBindBuffer(GL_ARRAY_BUFFER, buffers[0]);
    glBufferData(GL_ARRAY_BUFFER, vertices.size() * sizeof(vertices[0]), vertices.data(), GL_STATIC_DRAW);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 16, nullptr);
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, 16, reinterpret_cast<const void*>(8));
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, buffers[1]);
    glBufferData(GL_ELEMENT_ARRAY_BUFFER, indices.size() * sizeof(indices[0]), indices.data(), GL_STATIC_DRAW);
    target();
    glDisable(GL_CULL_FACE);
    glDisable(GL_DEPTH_TEST);
    glDisable(GL_BLEND);
    glClearColor(0, 0, 0, 0);
    auto render = [&](unsigned n, bool grouped, int clip)
    {
        glClear(GL_COLOR_BUFFER_BIT);
        glEnable(GL_SCISSOR_TEST);
        glScissor(0, 0, clip, 64);
        if (grouped)
            glMultiDrawElementsBaseVertex(GL_TRIANGLES, count.data(), GL_UNSIGNED_SHORT, ptr.data(), n, base.data());
        else
            for (unsigned i = 0; i != n; ++i)
                glDrawElementsBaseVertex(GL_TRIANGLES, count[i], GL_UNSIGNED_SHORT, ptr[i], base[i]);
        glDisable(GL_SCISSOR_TEST);
        ImageData image{};
        glReadPixels(0, 0, 64, 64, GL_RGBA, GL_UNSIGNED_BYTE, image.data());
        return image;
    };
    for (unsigned n : { 0, 1, 2, 3, 19, 127, 128 })
    {
        for (int w : { 0, 27, 64 })
        {
            auto expected = render(n, false, w);
            if (n && w == 64)
                check(std::any_of(expected.begin(), expected.end(), [](const Pixel& p) { return p[3]; }),
                    "Static reference must draw geometry");
            check(render(n, true, w) == expected, "Static mesh order, offsets and scissor");
        }
    }
    const auto expected = render(size, true, 64);
    glUseProgramStages(pipeline, GL_VERTEX_SHADER_BIT, stage(GL_VERTEX_SHADER, R"glsl(#version 410
// batch_default.vs
layout(location=0) in vec2 pos;
layout(location=1) in vec2 shade;
layout(location=4) in vec4 missing;
layout(location=8) out vec2 tint;
void main() { gl_Position = vec4(pos, 0, 1); tint = shade * missing.w + missing.xy + missing.zz; }
)glsl"));
    check(render(size, true, 64) == expected, "OpenGL default input in a static batch");
    check(render(size, false, 64) == expected, "Restore default input for a cached pipeline on a new encoder");
    count[0] = 0;
    count[50] = 0;
    check(render(size, false, 64) == render(size, true, 64), "Empty indexed ranges");
}


// Use the shipped pixel loop, including the near cutoff, jitter, and both
// samples of each iteration. Compare to the direct 40-tap march on the GPU.
void sunTests(GLuint pipeline, GLuint scene)
{
    std::ifstream file(XRAY_GL_SHADERS "/accum_volumetric_sun.ps");
    std::string source(std::istreambuf_iterator<char>{file}, {});
    auto block = [&](const char* start, const char* stop) {
        const auto first = source.find(start);
        const auto last = source.find(stop, first);
        check(first != std::string::npos && last != std::string::npos, "Shipped sun kernel");
        return source.substr(first, last - first);
    };
    auto shader = stage(GL_FRAGMENT_SHADER, R"glsl(#version 410
// sun_test.ps
#define float2 vec2
#define float3 vec3
#define int2 ivec2
#define RAY_SAMPLES 40
uniform sampler2D s_position;
uniform sampler2DShadow s_smap;
uniform mat4 m_shadow;
uniform vec4 pos_decompression_params;
layout(location=0) out vec4 SV_Target;
)glsl" + block("#define XR_SUN_BOUNDS", "#endif") + R"glsl(
void main() {
    vec4 pos2d = gl_FragCoord;
    vec4 J0 = vec4(fract(pos2d.x * .19) * 2. - 1.);
    float depth = .1 + mod(pos2d.x + 7. * pos2d.y, 71.) * .5 + texelFetch(s_position, ivec2(pos2d.xy), 0).x;
    float deltaDepth = depth * (40. - J0.x) / 1600.;
    vec3 dir = vec3(pos2d.xy * pos_decompression_params.zw - pos_decompression_params.xy, 1.);
    vec4 current = m_shadow * vec4(dir * depth, 1.);
    vec4 delta = m_shadow * vec4(dir * deltaDepth, 0.);
    float density = .005, res = 0.;
    vec4 ref = current;
    float z = depth, original = 0.;
    for (int j = 0; j < RAY_SAMPLES; ++j) {
        if (z > .3) original += density * textureLod(s_smap, ref.xyz / ref.w, 0.);
        z -= deltaDepth;
        ref -= delta;
    }
#define FILTER_LOW
#define XR_MAC_SUN_RAYS
)glsl" + block("#if defined(FILTER_LOW) && defined(XR_MAC_SUN_RAYS)", "#else") + R"glsl(
#endif
    ivec2 index = ivec2(pos2d.xy) / 32;
    vec2 stop = xrSunLimit[index.y * 256 + index.x];
    SV_Target = vec4(res == original, stop.x > .3, stop.y > .3, 1.);
}
)glsl");
    glUseProgramStages(pipeline, GL_FRAGMENT_SHADER_BIT, shader);
    glProgramUniform1i(shader, glGetUniformLocation(shader, "s_position"), 0);
    glProgramUniform1i(shader, glGetUniformLocation(shader, "s_smap"), 1);
    glProgramUniform4f(shader, glGetUniformLocation(shader, "pos_decompression_params"), 1,1,2.f/64,2.f/64);
    const GLint projection = glGetUniformLocation(shader, "m_shadow");
    float matrix[] = {.003f,0,0,0, 0,.003f,0,0, 0,0,0,0, .5f,.5f,.5f,1};
    glProgramUniformMatrix4fv(shader, projection, 1, GL_FALSE, matrix);

    const auto output = target();
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, scene);
    glActiveTexture(GL_TEXTURE1);
    GLuint shadow, sampler, depth;
    glGenTextures(1, &shadow);
    markTarget(shadow);
    glBindTexture(GL_TEXTURE_2D, shadow);
    glTexStorage2D(GL_TEXTURE_2D, 1, GL_DEPTH_COMPONENT32F, 4096, 4096);
    glGenSamplers(1, &sampler);
    glSamplerParameteri(sampler, GL_TEXTURE_COMPARE_MODE, GL_COMPARE_REF_TO_TEXTURE);
    glSamplerParameteri(sampler, GL_TEXTURE_COMPARE_FUNC, GL_LEQUAL);
    glSamplerParameteri(sampler, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glSamplerParameteri(sampler, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glBindSampler(1, sampler);
    glGenFramebuffers(1, &depth);
    glBindFramebuffer(GL_FRAMEBUFFER, depth);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_TEXTURE_2D, shadow, 0);
    glDrawBuffer(GL_NONE);
    auto clearShadow = [&](float value) {
        glBindFramebuffer(GL_FRAMEBUFFER, depth);
        glViewport(0,0,4096,4096);
        glClearDepthf(value);
        glClear(GL_DEPTH_BUFFER_BIT);
        hw->ensureEncoder();
        hw->end();
    };
    auto run = [&](float value, Pixel expected, const char* label, bool advance = true) {
        if (value >= 0)
            clearShadow(value);
        glBindFramebuffer(GL_FRAMEBUFFER, output);
        glViewport(0,0,64,64);
        glClear(GL_COLOR_BUFFER_BIT);
        glDrawElementsBaseVertex(GL_TRIANGLES, 6, GL_UNSIGNED_SHORT, reinterpret_cast<void*>(2), 1);
        ImageData image{};
        glReadPixels(0,0,64,64,GL_RGBA,GL_UNSIGNED_BYTE,image.data());
        for (int y = 8; y < 56; ++y)
            for (int x = 8; x < 56; ++x)
                check(image[y * 64 + x] == expected, label);
        if (advance) present();
    };
    run(1, {255,0,255,255}, "Guaranteed sun");
    run(-1, {255,0,0,255}, "No stale bounds before the first depth clear of a frame");
    run(0, {255,255,0,255}, "Guaranteed shadow");
    run(.5f, {255,0,0,255}, "Ambiguous depths keep all taps");
    check(!beginSunCascades(0) && !beginSunCascades(scene), "No cascades on a non-shadow texture");
    const auto original = hw->textures[shadow].image;
    const Pixel bright{255,0,255,255}, dark{255,255,0,255}, edge{255,0,0,255};
    for (unsigned frame = 0; frame < 2; ++frame)
    {
        check(beginSunCascades(shadow), "Prepare private sun maps");
        for (unsigned i = 0; i != 3; ++i)
        {
            selectSunCascade(i, true);
            clearShadow(i == 1 ? .5f : float((frame + (i == 0)) % 2));
        }
        selectSunCascade(0, false);
        run(-1, frame ? dark : bright, "Near shadow samples its own depth", false);
        selectSunCascade(1, false);
        run(-1, edge, "Middle shadow samples its own depth", false);
        selectSunCascade(2, false);
        check(hw->textures[shadow].image == original && !hw->cascades.name, "Restore original sun depth");
        run(-1, frame ? bright : dark, "Sun rays sample far depth after the final cascade");
    }
    matrix[11] = .001f;
    glProgramUniformMatrix4fv(shader, projection, 1, GL_FALSE, matrix);
    run(1, {255,0,0,255}, "Non-orthographic fallback");
}

void triangleTests()
{
    // Two triangles share an interior diagonal. Test nonzero base vertex and
    // an offset of two bytes, including the patch index alignment path.
    GLuint vao, buffers[2], pipeline;
    glGenVertexArrays(1, &vao);
    glBindVertexArray(vao);
    glGenBuffers(2, buffers);
    const float positions[] = {0,0, -.8f,-.8f, .8f,-.8f, .8f,.8f, -.8f,.8f};
    const uint16_t indices[] = {0, 0,1,2, 0,2,3};
    glBindBuffer(GL_ARRAY_BUFFER, buffers[0]);
    glBufferData(GL_ARRAY_BUFFER, sizeof(positions), positions, GL_STATIC_DRAW);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 8, nullptr);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, buffers[1]);
    glBufferData(GL_ELEMENT_ARRAY_BUFFER, sizeof(indices), indices, GL_STATIC_DRAW);
    glGenProgramPipelines(1, &pipeline);
    glBindProgramPipeline(pipeline);
    GLuint fb = target();
    const Pixel height{255, 0, 0, 255};
    auto bump = texture(&height);
    const auto ps = stage(GL_FRAGMENT_SHADER, R"glsl(#version 410
// patch_test.ps
layout(location=8) in vec2 uv;
layout(location=9) in vec4 eye;
layout(location=10) in vec3 t;
layout(location=11) in vec3 b;
layout(location=12) in vec3 n;
layout(location=0) out vec4 SV_Target;
uniform sampler2D s_bumpX;
uniform vec4 tint;
void main(){
    SV_Target = vec4((t.x+b.y+n.z)*.3, clamp(.5+eye.z*40.,0.,1.), texture(s_bumpX,uv).r, 1.) * tint;
}
)glsl");
    glUseProgramStages(pipeline, GL_FRAGMENT_SHADER_BIT, ps);
    glProgramUniform1i(ps, glGetUniformLocation(ps, "s_bumpX"), 0);
    auto tint = glGetUniformLocation(ps, "tint");
    glProgramUniform4f(ps, tint, 1,1,1,1);

    auto draw = [](bool indexed = true) {
        if (indexed)
            glDrawElementsBaseVertex(GL_TRIANGLES, 6, GL_UNSIGNED_SHORT, reinterpret_cast<void*>(2), 1);
        else
            glDrawArrays(GL_TRIANGLES, 1, 3);
    };
    auto read = [] {
        ImageData pixels{};
        glReadPixels(0, 0, 64,64, GL_RGBA, GL_UNSIGNED_BYTE, pixels.data());
        return pixels;
    };
    auto clear = [] {
        glClearColor(0,0,0,1);
        glClear(GL_COLOR_BUFFER_BIT);
    };
    int winding = 0;
    for (const std::string marker : {"", "(XR_HEAD)", "(XR_PN)", "(XR_HM)", "(XR_PN_HM)"})
    {
        std::string source = "#version 410\n// deffer_model_bump-hq" + marker + "_1.vs_4_0\n";
        source += R"glsl(
layout(location=0) in vec2 xy;
layout(location=8) out vec2 v2p_bumped_tcdh;
layout(location=9) out vec4 v2p_bumped_position;
layout(location=10) out vec3 v2p_bumped_M1;
layout(location=11) out vec3 v2p_bumped_M2;
layout(location=12) out vec3 v2p_bumped_M3;
uniform mat4 m_P;
uniform vec4 scale;
void main() {
    gl_Position = vec4(xy * scale.xy,0.,1.);
    v2p_bumped_tcdh = xy;
    v2p_bumped_position = gl_Position;
    v2p_bumped_M1 = vec3(1,0,0);
    v2p_bumped_M2 = vec3(0,1,0);
    v2p_bumped_M3 = normalize(vec3(xy*.12,1.));
}
)glsl";
        const auto vs = stage(GL_VERTEX_SHADER, source);
        glUseProgramStages(pipeline, GL_VERTEX_SHADER_BIT, vs);
        glProgramUniform4f(vs, glGetUniformLocation(vs, "scale"), 1, 1, 1, 1);
        const bool patch = !marker.empty();
        check((hw->programs[vs].fn->patch != nil) == patch, "Expected a native patch function");
        if (patch)
        {
            const auto matrix = glGetUniformLocation(vs, "m_P");
            check(matrix >= 0, "Patch projection not exposed");
            const float identity[] = {1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1};
            glProgramUniformMatrix4fv(vs, matrix, 1, GL_FALSE, identity);
        }
        clear();
        draw();
        auto pixels = read();
        const Pixel center = pixels[32 * 64 + 32];
        check(center[0] > 200 && center[2] == 255 && pixels[0][2] == 0, "Patch coverage");
        check(patch ? center[1] > 135 : std::abs(int(center[1])-128) <= 1, "Curvature and height displacement");
        for (int y=9; y<55; ++y)
            for (int x=9; x<55; ++x)
                check(pixels[y*64+x][2] == 255, "Interior edge split");
        // A native patch needs its own control points and edge table. The
        // multi-draw fast path must only share state for ordinary triangles.
        const GLsizei counts[] = { 3, 3 };
        const GLint bases[] = { 1, 1 };
        const void* offsets[] = { reinterpret_cast<const void*>(2), reinterpret_cast<const void*>(8) };
        clear();
        for (int i = 0; i < 2; ++i)
            glDrawElementsBaseVertex(GL_TRIANGLES, counts[i], GL_UNSIGNED_SHORT, offsets[i], bases[i]);
        const auto separate = read();
        clear();
        glMultiDrawElementsBaseVertex(GL_TRIANGLES, counts, GL_UNSIGNED_SHORT, offsets, 2, bases);
        check(read() == separate, "Tessellation and ordinary triangles in multi-draw");
        // Winding must remain identical across triangle/patch pipeline switches.
        glEnable(GL_CULL_FACE);
        glCullFace(GL_BACK);
        clear();
        draw();
        const int coverage = read()[24*64+39][2];
        if (!patch) winding = coverage;
        else check(coverage == winding, "Tessellator winding differs from ordinary draw");
        glDisable(GL_CULL_FACE);
        present();
    }
    check(hw->headTriangles && hw->pnTriangles && hw->heightTriangles, "No patch submissions");
    draw();
    auto fence = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
    check(glClientWaitSync(fence, 0, 0) == GL_TIMEOUT_EXPIRED, "Unsubmitted draw must be pending");
    auto status = glClientWaitSync(fence, GL_SYNC_FLUSH_COMMANDS_BIT, 1000000000);
    check(status == GL_CONDITION_SATISFIED || status == GL_ALREADY_SIGNALED, "Metal draw fence");
    check(glClientWaitSync(fence, 0, 0) == GL_ALREADY_SIGNALED, "Completed Metal draw");
    glDeleteSync(fence);
    // Change constants and update a sampled texture between draws on the same
    // queue. The old half of the framebuffer must retain the old texture.
    clear();
    glEnable(GL_SCISSOR_TEST);
    glScissor(0,0,32,64);
    draw();
    const Pixel dark{0,0,0,255};
    glBindTexture(GL_TEXTURE_2D, bump);
    glTexSubImage2D(GL_TEXTURE_2D,0,0,0,1,1,GL_RGBA,GL_UNSIGNED_BYTE,&dark);
    glScissor(32,0,32,64);
    glProgramUniform4f(ps, tint, 0,1,1,1);
    draw();
    glDisable(GL_SCISSOR_TEST);
    GLuint scene;
    GLuint copy = target(&scene);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, fb);
    glBlitFramebuffer(0,0,64,64,0,0,64,64,GL_COLOR_BUFFER_BIT,GL_NEAREST);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, copy);
    auto p = read();
    check(p[32*64+15][2] == 255 && p[32*64+49][2] == 0 && p[32*64+49][0] == 0, "Image update ordering");
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    std::array<uint8_t, 20> rgb{};
    rgb.fill(97);
    glReadPixels(15,31,3,2,GL_RGB,GL_UNSIGNED_BYTE,rgb.data());
    check(rgb[2] == 255 && rgb[17] == 255 && rgb[18] == 97, "Packed screenshot alignment");
    clear();
    draw(false);
    check(read()[20*64+40][1] != 0, "Ordinary draw after tessellation");
    present();

    // Use the same layout as the high-quality SSAO pass. Exercise adjacent
    // cells, the last tap, and the per-draw constant buffer in one pipeline.
    auto vsAo = stage(GL_VERTEX_SHADER, R"glsl(#version 410
// ao_test.vs
layout(location=0) in vec2 xy;
void main() { gl_Position = vec4(xy, 0., 1.); }
)glsl");
    auto psAo = stage(GL_FRAGMENT_SHADER, R"glsl(#version 410
// ao_test.ps
layout(std430, set = 1, binding = 0) readonly buffer XRAoOffsets
{
    vec2 xrAoOffsets[64 * 64 * 24];
};
uniform vec4 gain;
layout(location=0) out vec4 SV_Target;
void main() {
    SV_Target = gain * vec4(xrAoOffsets[23].y, xrAoOffsets[24].x,
                            xrAoOffsets[64 * 64 * 24 - 1].y, 1.);
}
)glsl");
    glUseProgramStages(pipeline, GL_VERTEX_SHADER_BIT, vsAo);
    glUseProgramStages(pipeline, GL_FRAGMENT_SHADER_BIT, psAo);
    const auto gain = glGetUniformLocation(psAo, "gain");
    check(gain >= 0, "SSAO constants");
    std::vector<float> offsets(aoFloatCount);
    offsets[47] = .25f;
    offsets[48] = .5f;
    offsets.back() = 1.f;
    setAoOffsets(offsets.data(), aoFloatCount);
    glProgramUniform4f(psAo, gain, 4,2,1,1);
    clear();
    glEnable(GL_SCISSOR_TEST);
    glScissor(0,0,32,64);
    draw();
    offsets[47] = 0;
    setAoOffsets(offsets.data(), aoFloatCount);
    glProgramUniform4f(psAo, gain, 4,2,0,1);
    glScissor(32,0,32,64);
    draw();
    glDisable(GL_SCISSOR_TEST);
    auto ao = read();
    check(ao[32*64+15] == Pixel{255,255,255,255} && ao[32*64+49] == Pixel{0,255,0,255},
        "SSAO table layout, rebinding and constant offsets");

    // The second draw must still see the scene before the first water draw.
    auto psWater = stage(GL_FRAGMENT_SHADER, R"glsl(#version 410
// water_soft.ps
uniform sampler2D s_image;
layout(location=0) out vec4 SV_Target;
void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    SV_Target = texelFetch(s_image, ivec2(63 - pixel.x, pixel.y), 0);
}
)glsl");
    glUseProgramStages(pipeline, GL_FRAGMENT_SHADER_BIT, psWater);
    glProgramUniform1i(psWater, glGetUniformLocation(psWater, "s_image"), 0);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, scene);
    auto mirror = [&] {
        glEnable(GL_SCISSOR_TEST);
        glScissor(0,0,32,64);
        draw();
        glScissor(32,0,32,64);
        draw();
        glDisable(GL_SCISSOR_TEST);
    };
    mirror();
    auto water = read();
    check(water[32*64+15] == ao[32*64+49] && water[32*64+49] == ao[32*64+15],
        "Water reads the original scene across multiple draws");
    mirror();
    check(read() == ao, "Water refreshes its scene copy after a pass boundary");
    present();
    sunTests(pipeline, scene);
}
} // namespace

int main()
{
    @autoreleasepool
    {
        priorityTests();
        completionTests();
        check(xrmetal::supported(), "An Apple GPU with BC texture support is required");
        check(xrmetal::diagnose(), "Offscreen diagnostic");
        check(xrmetal::create(nullptr, true), "Device initialization");
        treeArrayTests();
        streamTests(GL_ARRAY_BUFFER, 4 * 1024 * 1024);
        streamTests(GL_COPY_WRITE_BUFFER, 512 * 1024);
        detailDrawingTests();
        staticBatchTests();
        triangleTests();
        check(!hw->priority.focused && !hw->priority.raised, "No priority change in offscreen tests");
        xrmetal::destroy();
        std::puts("Metal GPU tests passed: color, winding, PN, displacement, edges, streams, readback, SSAO, reflections, vegetation, multi-draw, default inputs, sun cascades and rays");
    }
}
