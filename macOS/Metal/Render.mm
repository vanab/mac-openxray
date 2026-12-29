#include "Backend.h"

namespace xrmetal
{
namespace
{
MTLPrimitiveType primitive(GLenum type)
{
    switch (type)
    {
    case GL_POINTS: return MTLPrimitiveTypePoint;
    case GL_LINES: return MTLPrimitiveTypeLine;
    case GL_LINE_STRIP: return MTLPrimitiveTypeLineStrip;
    case GL_TRIANGLES: return MTLPrimitiveTypeTriangle;
    case GL_TRIANGLE_STRIP: return MTLPrimitiveTypeTriangleStrip;
    default: fail("Unsupported primitive");
    }
}

void colorTarget(MTLRenderPassColorAttachmentDescriptor* target, Texture& t)
{
    target.texture = t.image;
    target.clearColor = t.color;
    target.loadAction = (t.clear & GL_COLOR_BUFFER_BIT) ? MTLLoadActionClear : MTLLoadActionLoad;
    target.storeAction = MTLStoreActionStore;
    t.clear &= ~GL_COLOR_BUFFER_BIT;
}

void depthTarget(MTLRenderPassDescriptor* pass, Texture& t, bool stencil)
{
    auto z = pass.depthAttachment;
    z.texture = t.image;
    z.clearDepth = t.depth;
    z.loadAction = (t.clear & GL_DEPTH_BUFFER_BIT) ? MTLLoadActionClear : MTLLoadActionLoad;
    z.storeAction = MTLStoreActionStore;
    if (stencil)
    {
        auto s = pass.stencilAttachment;
        s.texture = t.image;
        s.clearStencil = t.stencil;
        s.loadAction = (t.clear & GL_STENCIL_BUFFER_BIT) ? MTLLoadActionClear : MTLLoadActionLoad;
        s.storeAction = MTLStoreActionStore;
    }
    t.clear = 0;
}
} // namespace

void Driver::attach(GLenum target, GLenum point, GLuint texture)
{
    auto& f = frames[target == GL_READ_FRAMEBUFFER ? readFB : drawFB];
    if (point >= GL_COLOR_ATTACHMENT0 && point <= GL_COLOR_ATTACHMENT3)
        f.colors[point - GL_COLOR_ATTACHMENT0] = texture;
    if (point == GL_DEPTH_ATTACHMENT || point == GL_DEPTH_STENCIL_ATTACHMENT)
        f.depth = texture;
    if (point == GL_STENCIL_ATTACHMENT || point == GL_DEPTH_STENCIL_ATTACHMENT)
        f.stencil = texture;
}

void Driver::clear(GLbitfield flags)
{
    if (!drawFB) return; // handled by the drawable load action
    auto& f = frames[drawFB];
    if (scissorOn)
    {
        clearRect(flags);
        return;
    }
    // Hold whole-target clears until the texture is actually needed.
    // Multiple consecutive bind/clear calls become a single tile load.
    if (encoder) end();
    for (unsigned i = 0; i < f.colors.size(); ++i)
        if ((flags & GL_COLOR_BUFFER_BIT) && (f.mask & (1u << i)) && f.colors[i])
        {
            auto& t = textures[f.colors[i]];
            t.color = clearColor;
            t.clear |= GL_COLOR_BUFFER_BIT;
        }
    if (f.depth && (flags & GL_DEPTH_BUFFER_BIT))
    {
        auto& t = textures[f.depth];
        t.depth = clearDepth;
        t.clear |= GL_DEPTH_BUFFER_BIT;
    }
    if (f.stencil && (flags & GL_STENCIL_BUFFER_BIT))
    {
        auto& t = textures[f.stencil];
        t.stencil = clearStencil;
        t.clear |= GL_STENCIL_BUFFER_BIT;
    }
}

void Driver::flushClear(Texture& t)
{
    if (!t.clear) return;
    @autoreleasepool
    {
        end();
        begin();
        auto pass = [MTLRenderPassDescriptor renderPassDescriptor];
        if (t.clear & GL_COLOR_BUFFER_BIT)
            colorTarget(pass.colorAttachments[0], t);
        else
            depthTarget(pass, t, t.image.pixelFormat == MTLPixelFormatDepth32Float_Stencil8);
        [[cmd renderCommandEncoderWithDescriptor:pass] endEncoding];
        ++passes;
    }
}

// Water samples the pre-water scene at arbitrary reflection coordinates.
// Preserve it once per pass so draws never sample a writable attachment.
void Driver::snapshotColor(GLuint index)
{
    end();
    begin();
    @autoreleasepool
    {
        auto src = textures[index].image;
        if (!reflectionColor || reflectionColor.width != src.width || reflectionColor.height != src.height ||
            reflectionColor.pixelFormat != src.pixelFormat)
        {
            auto d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:src.pixelFormat
                width:src.width height:src.height mipmapped:NO];
            d.storageMode = MTLStorageModePrivate;
            d.usage = MTLTextureUsageShaderRead;
            reflectionColor = [device newTextureWithDescriptor:d];
            if (!reflectionColor) fail("Reflection color allocation");
        }
        auto blit = [cmd blitCommandEncoder];
        [blit copyFromTexture:src sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
            sourceSize:MTLSizeMake(src.width, src.height, 1) toTexture:reflectionColor destinationSlice:0
            destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
        [blit endEncoding];
    }
}

void Driver::ensureEncoder()
{
    auto& f = frames[drawFB];
    if (encoder && attachments == f) return;
    @autoreleasepool
    {
        end();
        begin();
        auto pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.visibilityResultBuffer = visibility;
        width = height = UINT32_MAX;
        attachments = f;
        encoded = {};
        auto& key = encoded.key;
        auto extent = [&](Texture& t) {
            width = std::min(width, unsigned(t.image.width));
            height = std::min(height, unsigned(t.image.height));
            key.samples = uint32_t(t.image.sampleCount);
            t.used = serial;
        };
        for (unsigned i = 0; i < f.colors.size(); ++i)
        {
            if (!(f.mask & (1u << i)) || !f.colors[i]) continue;
            auto& t = textures[f.colors[i]];
            key.colors[i] = uint32_t(t.image.pixelFormat);
            extent(t);
            colorTarget(pass.colorAttachments[i], t);
        }
        if (f.depth)
        {
            auto& z = textures[f.depth];
            extent(z);
            key.depth = uint32_t(z.image.pixelFormat);
            if (f.stencil && key.depth == MTLPixelFormatDepth32Float_Stencil8)
                key.stencil = key.depth;
            if (z.clear & GL_DEPTH_BUFFER_BIT) z.depthFrame = frame;
            depthTarget(pass, z, key.stencil != 0);
        }
        if (!width || !height || width == UINT32_MAX) fail("Missing render attachment");
        pass.renderTargetWidth = width;
        pass.renderTargetHeight = height;
        encoder = [cmd renderCommandEncoderWithDescriptor:pass];
        if (!encoder) fail("Cannot encode render pass");
        ++passes;
        [encoder setFrontFacingWinding:MTLWindingClockwise];
        if (activeQuery)
            [encoder setVisibilityResultMode:MTLVisibilityResultModeCounting offset:queries[activeQuery].offset];
    }
}

static constexpr size_t detailBytes = 4 * 4 * sizeof(float);

// Metal's storage buffer is optional. Shaders that still use a fixed
// uniform array, including OpenGL and older mod shaders, take the old path.
bool hasDetailRows()
{
    if (!hw) return false;
    const auto& vs = hw->programs[hw->stages[hw->pipeline].vs];
    return vs.fn && vs.fn->meta.usesDetailRows;
}

unsigned drawDetails(unsigned first, int vertex, unsigned indices, unsigned instances, const void* rows, unsigned geometry)
{
    if (!instances) return 0;
    if (!rows || !indices || !geometry || instances > detailCapacity ||
        (instances > geometry && geometry < detailGroupSize))
        fail("Invalid vegetation geometry");

    // Every mesh copy in the existing index buffer references four new
    // transform rows. Repeat just the first group, then its leading meshes
    // for the tail. This preserves order, including for alpha-tested draws.
    const unsigned width = instances <= geometry ? instances : detailGroupSize;
    const unsigned groups = instances / width, rem = instances % width;
    hw->draw(GL_TRIANGLES, size_t(indices) * width, first * sizeof(GLushort), vertex, groups, true, rows, width);
    if (!rem) return 1;
    hw->draw(GL_TRIANGLES, size_t(indices) * rem, first * sizeof(GLushort), vertex, 1, true,
        static_cast<const uint8_t*>(rows) + size_t(groups) * width * detailBytes, rem);
    return 2;
}

void Driver::draw(GLenum topology, size_t count, size_t first, int base, size_t instances, bool indexed,
    const void* detailRows, unsigned detailCount, const DrawList* batch)
{
    if (!count || !instances || !viewport.width || !viewport.height) return;
    const auto pair = stages[pipeline];
    auto& vs = programs[pair.vs];
    auto& ps = programs[pair.ps];
    if (!vs.fn) fail("Draw without vertex stage");
    auto& mesh = meshes[vao];
    auto& vb = buffers[mesh.vertices];
    auto& ib = buffers[mesh.indices];
    if (!vb.storage || (indexed && !ib.storage)) fail("Incomplete geometry");
    if (indexed && (first > ib.length || count > (ib.length - first) / sizeof(GLushort)))
        fail("Index range exceeds buffer");
    const auto& target = frames[drawFB];
    GLuint reflection = 0;
    for (auto* program : {&vs, &ps})
        for (unsigned i = 0; i < program->imageCount; ++i)
        {
            auto& unit = units.at(program->units[i]);
            const auto& uniform = program->fn->meta.uniforms[i];
            const auto index = unit.binding(uniform.type);
            auto& t = textures[index];
            if (t.clear) flushClear(t);
            if (index && index == target.colors[0] && (target.mask & 1) &&
                uniform.type == GL_SAMPLER_2D && uniform.name == "s_image")
                reflection = index;
        }

    if (reflection && (!encoder || attachments != target || encoded.reflectionSource != reflection))
        snapshotColor(reflection);
    Buffer limits = ps.fn && ps.fn->meta.usesSunBounds ? sunBounds(ps) : nil;
    ensureEncoder();
    if (limits) [encoder setFragmentBuffer:limits offset:0 atIndex:sunBufferIndex];
    if (reflection) encoded.reflectionSource = reflection;
    MTLScissorRect rect{0,0,width,height};
    if (scissorOn)
    {
        int x = std::max(0, scissor.x), y = std::max(0, scissor.y);
        int right = std::min(int(width), scissor.x + scissor.w);
        int bottom = std::min(int(height), scissor.y + scissor.h);
        if (x >= right || y >= bottom) return;
        rect = MTLScissorRect{NSUInteger(x),NSUInteger(y),NSUInteger(right-x),NSUInteger(bottom-y)};
    }

    auto& key = encoded.key;
    const bool firstDraw = !encoded.valid;
    const bool patch = vs.fn->patch && indexed && topology == GL_TRIANGLES && count % 3 == 0 &&
        instances == 1 && base >= 0 && usePatches(vs, ps);
    if (firstDraw || key.vs != pair.vs || key.ps != pair.ps || key.patch != patch ||
        key.layout != mesh.layout || key.blend != blend)
    {
        key.vs = pair.vs;
        key.ps = pair.ps;
        key.patch = patch;
        key.layout = mesh.layout;
        key.blend = blend;
        const auto& renderState = state(key);
        [encoder setRenderPipelineState:renderState.object];
        if (renderState.needsDefaultInput && !encoded.hasDefaultInput)
        {
            static constexpr float defaults[] = {0, 0, 0, 1};
            [encoder setVertexBytes:defaults length:sizeof(defaults) atIndex:2];
            encoded.hasDefaultInput = true;
        }
    }
    DepthState ds = depth;
    if (!key.depth) ds.test = 0;
    if (!key.stencil) ds.stencil = 0;
    if (firstDraw || encoded.depth != ds)
    {
        encoded.depth = ds;
        [encoder setDepthStencilState:depthStencil(ds)];
    }
    if (firstDraw || std::memcmp(&encoded.viewport, &viewport, sizeof(viewport)))
    {
        encoded.viewport = viewport;
        [encoder setViewport:viewport];
    }
    if (firstDraw || std::memcmp(&encoded.scissor, &rect, sizeof(rect)))
    {
        encoded.scissor = rect;
        [encoder setScissorRect:rect];
    }
    if (encoded.stencilRef != stencilRef)
    {
        encoded.stencilRef = stencilRef;
        [encoder setStencilReferenceValue:stencilRef];
    }
    const auto mode = !culling ? MTLCullModeNone : cull == GL_BACK ? MTLCullModeBack : MTLCullModeFront;
    if (encoded.cull != mode)
    {
        encoded.cull = mode;
        [encoder setCullMode:mode];
    }
    if (encoded.wire != wire)
    {
        encoded.wire = wire;
        [encoder setTriangleFillMode:wire ? MTLTriangleFillModeLines : MTLTriangleFillModeFill];
    }
    const size_t offset = patch ? size_t(base) * key.layout.stride : 0;
    if (offset >= vb.length) fail("Vertex offset exceeds buffer");
    if (encoded.vertices != (__bridge const void*)vb.storage || encoded.vertexOffset != offset)
    {
        encoded.vertices = (__bridge const void*)vb.storage;
        encoded.vertexOffset = offset;
        [encoder setVertexBuffer:vb.storage offset:offset atIndex:geometrySlot];
    }
    encoded.valid = true;
    if (vs.fn->meta.usesDetailRows || detailRows)
    {
        if (!detailRows || !detailCount || !vs.fn->meta.usesDetailRows || patch ||
            instances > detailCapacity / detailCount || (instances > 1 && detailCount != detailGroupSize))
            fail("Invalid vegetation instance batch", vs.fn->meta.name.c_str());
        Buffer page = nil;
        size_t pos = 0;
        const size_t bytes = instances * detailCount * detailBytes;
        allocateUpload(bytes, page, pos);
        std::memcpy(static_cast<uint8_t*>(page.contents) + pos, detailRows, bytes);
        [encoder setVertexBuffer:page offset:pos atIndex:detailBufferIndex];
    }
    bind(vs, true, instances);
    if (ps.fn) bind(ps, false);
    ++draws;
    vb.used = serial;
    if (indexed)
    {
        ib.used = serial;
        if (batch)
        {
            // Encode the very same draws in order, preserving index buffers
            // and base vertices. Only the common state is bound once.
            if (patch || instances != 1 || topology != GL_TRIANGLES) fail("Invalid static batch");
            for (unsigned i = 0; i < batch->size; ++i)
            {
                const size_t start = uintptr_t(batch->offsets[i]);
                const size_t length = batch->counts[i];
                if (start > ib.length || length > (ib.length - start) / sizeof(GLushort))
                    fail("Static index range exceeds buffer");
                [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:length indexType:MTLIndexTypeUInt16
                    indexBuffer:ib.storage indexBufferOffset:start instanceCount:1 baseVertex:batch->bases[i] baseInstance:0];
            }
            draws += batch->size - 1;
            return;
        }
        if (patch)
            return drawPatches(vs, ps, ib, first, count);
        [encoder drawIndexedPrimitives:primitive(topology) indexCount:count indexType:MTLIndexTypeUInt16
            indexBuffer:ib.storage indexBufferOffset:first instanceCount:instances baseVertex:base baseInstance:0];
    }
    else [encoder drawPrimitives:primitive(topology) vertexStart:first vertexCount:count instanceCount:instances];
}
} // namespace xrmetal
