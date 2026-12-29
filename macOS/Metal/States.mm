#include "Backend.h"

namespace xrmetal
{
MTLCompareFunction compare(GLenum v)
{
    if (v >= GL_NEVER && v <= GL_ALWAYS)
        return MTLCompareFunction(v - GL_NEVER);
    fail("Unknown depth comparison");
}

namespace
{
MTLStencilOperation stencil(GLenum v)
{
    switch (v)
    {
    case GL_KEEP: return MTLStencilOperationKeep;
    case GL_ZERO: return MTLStencilOperationZero;
    case GL_REPLACE: return MTLStencilOperationReplace;
    case GL_INCR: return MTLStencilOperationIncrementClamp;
    case GL_DECR: return MTLStencilOperationDecrementClamp;
    case GL_INVERT: return MTLStencilOperationInvert;
    case GL_INCR_WRAP: return MTLStencilOperationIncrementWrap;
    case GL_DECR_WRAP: return MTLStencilOperationDecrementWrap;
    default: fail("Unknown stencil operation");
    }
}

MTLBlendFactor factor(GLenum v)
{
    switch (v)
    {
    case GL_ZERO: return MTLBlendFactorZero;
    case GL_ONE: return MTLBlendFactorOne;
    case GL_SRC_COLOR: return MTLBlendFactorSourceColor;
    case GL_ONE_MINUS_SRC_COLOR: return MTLBlendFactorOneMinusSourceColor;
    case GL_DST_COLOR: return MTLBlendFactorDestinationColor;
    case GL_ONE_MINUS_DST_COLOR: return MTLBlendFactorOneMinusDestinationColor;
    case GL_SRC_ALPHA: return MTLBlendFactorSourceAlpha;
    case GL_ONE_MINUS_SRC_ALPHA: return MTLBlendFactorOneMinusSourceAlpha;
    case GL_DST_ALPHA: return MTLBlendFactorDestinationAlpha;
    case GL_ONE_MINUS_DST_ALPHA: return MTLBlendFactorOneMinusDestinationAlpha;
    case GL_SRC_ALPHA_SATURATE: return MTLBlendFactorSourceAlphaSaturated;
    case GL_CONSTANT_COLOR: return MTLBlendFactorBlendColor;
    case GL_ONE_MINUS_CONSTANT_COLOR: return MTLBlendFactorOneMinusBlendColor;
    case GL_CONSTANT_ALPHA: return MTLBlendFactorBlendAlpha;
    case GL_ONE_MINUS_CONSTANT_ALPHA: return MTLBlendFactorOneMinusBlendAlpha;
    default: fail("Unknown blend factor");
    }
}

MTLBlendOperation operation(GLenum v)
{
    switch (v)
    {
    case GL_FUNC_ADD: return MTLBlendOperationAdd;
    case GL_FUNC_SUBTRACT: return MTLBlendOperationSubtract;
    case GL_FUNC_REVERSE_SUBTRACT: return MTLBlendOperationReverseSubtract;
    case GL_MIN: return MTLBlendOperationMin;
    case GL_MAX: return MTLBlendOperationMax;
    default: fail("Unknown blend operation");
    }
}

MTLSamplerAddressMode address(GLenum v)
{
    switch (v)
    {
    case GL_CLAMP_TO_EDGE: return MTLSamplerAddressModeClampToEdge;
    case GL_CLAMP_TO_BORDER: return MTLSamplerAddressModeClampToBorderColor;
    case GL_MIRRORED_REPEAT: return MTLSamplerAddressModeMirrorRepeat;
    default: return MTLSamplerAddressModeRepeat;
    }
}
} // namespace

void Driver::enable(GLenum feature, bool on)
{
    switch (feature)
    {
    case GL_DEPTH_TEST: depth.test = on; break;
    case GL_STENCIL_TEST: depth.stencil = on; break;
    case GL_SCISSOR_TEST: scissorOn = on; break;
    case GL_BLEND: blend.enabled = on; break;
    case GL_CULL_FACE: culling = on; break;
    default: fail("Unsupported render feature");
    }
}

id<MTLSamplerState> Driver::sampler(Sampler& s)
{
    if (s.state) return s.state;
    auto& key = s.key;
    auto& cached = samplerStates[key];
    if (!cached) @autoreleasepool
    {
        auto d = [MTLSamplerDescriptor new];
        d.sAddressMode = address(key.s);
        d.tAddressMode = address(key.t);
        d.rAddressMode = address(key.r);
        d.borderColor = key.border == 2 ? MTLSamplerBorderColorOpaqueWhite :
            (key.border ? MTLSamplerBorderColorOpaqueBlack : MTLSamplerBorderColorTransparentBlack);
        d.magFilter = key.mag == GL_NEAREST ? MTLSamplerMinMagFilterNearest : MTLSamplerMinMagFilterLinear;
        d.minFilter = key.min == GL_NEAREST || key.min == GL_NEAREST_MIPMAP_NEAREST ||
            key.min == GL_NEAREST_MIPMAP_LINEAR ? MTLSamplerMinMagFilterNearest : MTLSamplerMinMagFilterLinear;
        d.mipFilter = key.min == GL_LINEAR || key.min == GL_NEAREST ? MTLSamplerMipFilterNotMipmapped :
            (key.min == GL_NEAREST_MIPMAP_NEAREST || key.min == GL_LINEAR_MIPMAP_NEAREST ?
                MTLSamplerMipFilterNearest : MTLSamplerMipFilterLinear);
        d.maxAnisotropy = std::clamp(key.anisotropy, 1u, 16u);
        if (key.mode == GL_COMPARE_REF_TO_TEXTURE) d.compareFunction = compare(key.func);
        cached = [device newSamplerStateWithDescriptor:d];
        if (!cached) fail("Sampler creation");
    }
    return s.state = cached;
}

id<MTLDepthStencilState> Driver::depthStencil(const DepthState& key)
{
    auto& cached = depthStates[key];
    if (!cached) @autoreleasepool
    {
        auto d = [MTLDepthStencilDescriptor new];
        d.depthWriteEnabled = key.test && key.write;
        d.depthCompareFunction = key.test ? compare(key.function) : MTLCompareFunctionAlways;
        if (key.stencil)
        {
            auto s = [MTLStencilDescriptor new];
            s.stencilCompareFunction = compare(key.compare);
            s.readMask = key.readMask;
            s.writeMask = key.writeMask;
            s.stencilFailureOperation = stencil(key.fail);
            s.depthFailureOperation = stencil(key.zfail);
            s.depthStencilPassOperation = stencil(key.pass);
            d.frontFaceStencil = s;
            d.backFaceStencil = s;
        }
        cached = [device newDepthStencilStateWithDescriptor:d];
        if (!cached) fail("Depth state creation");
    }
    return cached;
}

const RenderState& Driver::state(const PipelineKey& key)
{
    auto& result = renderStates[key];
    auto& cached = result.object;
    if (cached) return result;
    @autoreleasepool
    {
        auto& v = *programs[key.vs].fn;
        auto* p = programs[key.ps].fn.get();
        auto d = [MTLRenderPipelineDescriptor new];
        d.label = [NSString stringWithFormat:@"%s | %s",v.meta.name.c_str(),p ? p->meta.name.c_str() : "depth"];
        d.vertexFunction = key.patch ? v.patch : v.code;
        d.fragmentFunction = p ? p->code : nil;
        d.depthAttachmentPixelFormat = MTLPixelFormat(key.depth);
        d.stencilAttachmentPixelFormat = MTLPixelFormat(key.stencil);
        d.rasterSampleCount = key.samples;
        for (unsigned i = 0; i < key.colors.size(); ++i)
        {
            if (!key.colors[i]) continue;
            auto col = d.colorAttachments[i];
            col.pixelFormat = MTLPixelFormat(key.colors[i]);
            col.writeMask = p && (p->meta.outputs & (1u << i)) ?
                MTLColorWriteMask(key.blend.writeMask) : MTLColorWriteMaskNone;
            if (key.blend.enabled && col.writeMask)
            {
                col.blendingEnabled = YES;
                col.rgbBlendOperation = operation(key.blend.rgbOp);
                col.alphaBlendOperation = operation(key.blend.alphaOp);
                col.sourceRGBBlendFactor = factor(key.blend.rgbSrc);
                col.destinationRGBBlendFactor = factor(key.blend.rgbDest);
                col.sourceAlphaBlendFactor = factor(key.blend.alphaSrc);
                col.destinationAlphaBlendFactor = factor(key.blend.alphaDest);
            }
        }
        auto layout = [MTLVertexDescriptor vertexDescriptor];
        layout.layouts[geometrySlot].stride = key.layout.stride;
        if (key.patch)
        {
            d.tessellationPartitionMode = MTLTessellationPartitionModeInteger;
            d.maxTessellationFactor = 4;
            d.tessellationFactorFormat = MTLTessellationFactorFormatHalf;
            d.tessellationControlPointIndexType = MTLTessellationControlPointIndexTypeUInt16;
            d.tessellationFactorStepFunction = MTLTessellationFactorStepFunctionConstant;
            d.tessellationOutputWindingOrder = MTLWindingCounterClockwise;
            layout.layouts[geometrySlot].stepFunction = MTLVertexStepFunctionPerPatchControlPoint;
        }
        else layout.layouts[geometrySlot].stepFunction = MTLVertexStepFunctionPerVertex;
        for (unsigned i = 0; i < maxAttributes; ++i)
        {
            if (!(v.meta.attributes & (1u << i))) continue;
            auto field = layout.attributes[i];
            const auto attr = key.layout.attributes[i];
            if (attr.format)
            {
                field.bufferIndex = geometrySlot;
                field.offset = attr.offset;
                field.format = MTLVertexFormat(attr.format);
            }
            else
            {
                // A disabled generic input in legacy vertex declarations
                // reads the OpenGL default (0,0,0,1).
                result.needsDefaultInput = true;
                field.bufferIndex = 2;
                field.format = MTLVertexFormatFloat4;
                layout.layouts[2].stride = 16;
                layout.layouts[2].stepFunction = MTLVertexStepFunctionConstant;
                layout.layouts[2].stepRate = 0;
            }
        }
        d.vertexDescriptor = layout;
        NSError* error = nil;
        cached = [device newRenderPipelineStateWithDescriptor:d error:&error];
        if (!cached) fail(d.label.UTF8String, error.localizedDescription.UTF8String);
    }
    return result;
}
} // namespace xrmetal
