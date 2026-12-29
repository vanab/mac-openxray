#include "Backend.h"

namespace xrmetal
{
void Driver::initializeBuiltins()
{
    static const char* source = R"msl(
#include <metal_stdlib>
using namespace metal;
struct Screen { float4 position [[position]]; float2 uv; };
vertex Screen screen(uint i [[vertex_id]], constant float4& region [[buffer(0)]])
{
    float2 uv = float2((i << 1) & 2, i & 2);
    return {float4(uv * float2(2,-2) + float2(-1,1), 0, 1), region.xy + region.zw * uv};
}
fragment float4 copyImage(Screen pixel [[stage_in]], texture2d<float> src [[texture(0)]],
                          sampler filter [[sampler(0)]])
{
    return src.sample(filter, pixel.uv);
}
fragment float4 solid(constant float4& color [[buffer(0)]]) { return color; }
)msl";
    NSError* error = nil;
    builtin = [device newLibraryWithSource:[NSString stringWithUTF8String:source] options:nil error:&error];
    if (!builtin) fail("Compiling presentation pass",error.localizedDescription.UTF8String);

    // Some legacy pass variants declare an optional texture even when the
    // material has no corresponding map. Supply a valid view of the right type.
    for (unsigned i = 0; i < dummy.size(); ++i)
    {
        auto d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:
            (i == 3 ? MTLPixelFormatDepth32Float : MTLPixelFormatRGBA8Unorm) width:1 height:1 mipmapped:NO];
        d.textureType = i == 1 ? MTLTextureTypeCube : i == 2 ? MTLTextureType3D : MTLTextureType2D;
        d.storageMode = i == 3 ? MTLStorageModePrivate : MTLStorageModeShared;
        d.usage = i == 3 ? (MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget) : MTLTextureUsageShaderRead;
        dummy[i] = [device newTextureWithDescriptor:d];
        if (i == 3)
        {
            Texture z;
            z.image = dummy[i];
            z.clear = GL_DEPTH_BUFFER_BIT;
            flushClear(z);
        }
        else
        {
            const uint32_t black = 0xff000000u;
            for (int face = 0; face < (i == 1 ? 6 : 1); ++face)
                [dummy[i] replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 slice:face
                    withBytes:&black bytesPerRow:4 bytesPerImage:(i == 2 ? 4 : 0)];
        }
    }
}

namespace
{
enum class Action : uint32_t { Copy, Color, Depth };

Pipeline screenState(Driver& d, Image target, Action action)
{
    const uint64_t hash = (uint64_t(action)<<32) | target.pixelFormat;
    auto& cached = d.blitStates[hash];
    if (!cached)
    {
        auto state = [MTLRenderPipelineDescriptor new];
        state.vertexFunction = [d.builtin newFunctionWithName:@"screen"];
        if (action == Action::Depth)
        {
            state.depthAttachmentPixelFormat = target.pixelFormat;
            if (target.pixelFormat == MTLPixelFormatDepth32Float_Stencil8)
                state.stencilAttachmentPixelFormat = target.pixelFormat;
        }
        else
        {
            state.colorAttachments[0].pixelFormat = target.pixelFormat;
            state.fragmentFunction = [d.builtin newFunctionWithName:action == Action::Copy ? @"copyImage" : @"solid"];
        }
        NSError* error = nil;
        cached = [d.device newRenderPipelineStateWithDescriptor:state error:&error];
        if (!cached) fail("2D pipeline", error.localizedDescription.UTF8String);
    }
    return cached;
}
} // namespace

void Driver::clearRect(GLbitfield flags)
{
    @autoreleasepool
    {
        end();
        begin();
        auto& f = frames[drawFB];
        for (int i = -1; i < 4; ++i)
        {
            const bool z = i < 0;
            if (z ? !(flags & GL_DEPTH_BUFFER_BIT) :
                !(flags & GL_COLOR_BUFFER_BIT) || !(f.mask & (1u << i))) continue;
            auto& target = textures[z ? f.depth : f.colors[i]];
            if (!target.image) continue;
            flushClear(target);
            const int x = std::max(scissor.x,0), y = std::max(scissor.y,0);
            const int w = std::min(scissor.x + scissor.w, int(target.image.width)) - x;
            const int h = std::min(scissor.y + scissor.h, int(target.image.height)) - y;
            if (w <= 0 || h <= 0) continue;
            auto pass = [MTLRenderPassDescriptor renderPassDescriptor];
            if (z)
            {
                pass.depthAttachment.texture = target.image;
                pass.depthAttachment.loadAction = MTLLoadActionLoad;
                pass.depthAttachment.storeAction = MTLStoreActionStore;
                if (target.image.pixelFormat == MTLPixelFormatDepth32Float_Stencil8)
                {
                    pass.stencilAttachment.texture = target.image;
                    pass.stencilAttachment.loadAction = MTLLoadActionLoad;
                    pass.stencilAttachment.storeAction = MTLStoreActionStore;
                }
            }
            else
            {
                pass.colorAttachments[0].texture = target.image;
                pass.colorAttachments[0].loadAction = MTLLoadActionLoad;
                pass.colorAttachments[0].storeAction = MTLStoreActionStore;
            }
            auto enc = [cmd renderCommandEncoderWithDescriptor:pass];
            [enc setRenderPipelineState:screenState(*this,target.image,z ? Action::Depth : Action::Color)];
            const float color[] = {float(clearColor.red),float(clearColor.green),float(clearColor.blue),float(clearColor.alpha)};
            [enc setVertexBytes:color length:16 atIndex:0];
            if (z)
            {
                DepthState ds;
                ds.test = ds.write = 1;
                ds.function = GL_ALWAYS;
                [enc setDepthStencilState:depthStencil(ds)];
            }
            else [enc setFragmentBytes:color length:16 atIndex:0];
            [enc setViewport:MTLViewport{double(x),double(y),double(w),double(h),clearDepth,clearDepth}];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [enc endEncoding];
            ++passes;
        }
    }
}

void Driver::blit(int sx, int sy, int ex, int ey, int x, int y, int right, int bottom, GLenum filter)
{
    @autoreleasepool
    {
        auto& source = textures[sourceColor()];
        if (!source.image || right <= x || bottom <= y) return;
        end();
        begin();
        flushClear(source);
        Image src = source.image;
        Image dst;
        if (drawFB)
        {
            auto& f = frames[drawFB];
            auto& target = textures[f.colors[0]];
            dst = target.image;
            if (x == 0 && y == 0 && right == int(dst.width) && bottom == int(dst.height))
                target.clear = 0;
            else flushClear(target);
            if (dst && dst.pixelFormat == src.pixelFormat && right-x == ex-sx && bottom-y == ey-sy &&
                src.sampleCount == 1 && dst.sampleCount == 1)
            {
                auto blitter = [cmd blitCommandEncoder];
                [blitter copyFromTexture:src sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(sx,sy,0)
                    sourceSize:MTLSizeMake(ex-sx,ey-sy,1) toTexture:dst destinationSlice:0
                    destinationLevel:0 destinationOrigin:MTLOriginMake(x,y,0)];
                [blitter endEncoding];
                return;
            }
        }
        else
        {
            if (!layer) return;
            if (!drawable) drawable = [layer nextDrawable];
            if (!drawable) return;
            dst = drawable.texture;
        }
        if (!dst) fail("Missing destination for presentation");
        auto pass = [MTLRenderPassDescriptor renderPassDescriptor];
        auto color = pass.colorAttachments[0];
        color.texture = dst;
        color.loadAction = drawFB ? MTLLoadActionLoad : MTLLoadActionClear;
        color.clearColor = MTLClearColorMake(0,0,0,1);
        color.storeAction = MTLStoreActionStore;
        auto enc = [cmd renderCommandEncoderWithDescriptor:pass];
        [enc setRenderPipelineState:screenState(*this,dst,Action::Copy)];
        if (!drawFB) std::swap(sy,ey);
        const float region[] = {float(sx)/src.width, float(sy)/src.height,
            float(ex-sx)/src.width, float(ey-sy)/src.height};
        Sampler s;
        s.key.s = s.key.t = GL_CLAMP_TO_EDGE;
        s.key.min = s.key.mag = filter;
        [enc setFragmentTexture:src atIndex:0];
        [enc setFragmentSamplerState:sampler(s) atIndex:0];
        [enc setVertexBytes:region length:16 atIndex:0];
        [enc setViewport:MTLViewport{double(x),double(drawFB ? y : int(dst.height)-bottom),
            double(right-x),double(bottom-y),0,1}];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [enc endEncoding];
        ++passes;
    }
}

void Driver::read(int x, int y, int w, int h, GLenum format, GLenum type, void* pixels)
{
    @autoreleasepool
    {
        auto& t = textures[sourceColor()];
        if (!t.image || x < 0 || y < 0 || x+w > int(t.image.width) || y+h > int(t.image.height))
            fail("Invalid screenshot region");
        end();
        begin();
        flushClear(t);
        const bool half = t.image.pixelFormat == MTLPixelFormatRGBA16Float;
        if ((!half && t.image.pixelFormat != MTLPixelFormatRGBA8Unorm) ||
            (type != GL_UNSIGNED_BYTE && type != GL_HALF_FLOAT) ||
            (format != GL_RGB && format != GL_RGBA))
            fail("Unsupported screenshot format");
        const size_t pixelSize = half ? 8 : 4;
        const size_t pitch = (w * pixelSize + 255) & ~size_t(255);
        auto buffer = [device newBufferWithLength:pitch*h options:shared];
        auto copy = [cmd blitCommandEncoder];
        [copy copyFromTexture:t.image sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(x,y,0)
            sourceSize:MTLSizeMake(w,h,1) toBuffer:buffer destinationOffset:0
            destinationBytesPerRow:pitch destinationBytesPerImage:pitch*h];
        [copy endEncoding];
        submit(true);
        const int channels = format == GL_RGB ? 3 : 4;
        const size_t row = w * channels * (type == GL_HALF_FLOAT ? 2 : 1);
        const size_t stride = (row + packAlignment - 1) & ~size_t(packAlignment - 1);
        for (int j = 0; j < h; ++j)
        {
            auto* src = static_cast<const uint8_t*>(buffer.contents) + pitch*j;
            auto* dst = static_cast<uint8_t*>(pixels) + stride*j;
            if (half == (type == GL_HALF_FLOAT))
            {
                if (channels == 4) std::memcpy(dst,src,row);
                else for (int i=0; i<w; ++i)
                    std::memcpy(dst + i*3*pixelSize/4, src + i*pixelSize, 3*pixelSize/4);
            }
            else for (int i=0; i<w; ++i)
                for (int c=0; c<channels; ++c)
                {
                    if (half)
                        dst[i*channels+c] = std::clamp(float(reinterpret_cast<const __fp16*>(src)[i*4+c]),0.f,1.f)*255.f+.5f;
                    else
                        reinterpret_cast<__fp16*>(dst)[i*channels+c] = float(src[i*4+c])/255.f;
                }
        }
    }
}
} // namespace xrmetal
