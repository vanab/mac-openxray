#include "Backend.h"

namespace xrmetal
{
GLuint& Driver::boundBuffer(GLenum target)
{
    switch (target)
    {
    case GL_ARRAY_BUFFER: return vertexBuffer;
    case GL_ELEMENT_ARRAY_BUFFER: return meshes[vao].indices;
    case GL_COPY_READ_BUFFER: return copyRead;
    case GL_COPY_WRITE_BUFFER: return copyWrite;
    case GL_PIXEL_UNPACK_BUFFER: return pixelBuffer;
    default: fail("Unknown buffer binding");
    }
}

void Driver::data(GLenum target, size_t bytes, const void* src)
{
    auto& b = buffers[boundBuffer(target)];
    b.patches.clear();
    b.length = bytes;
    b.storage = bytes ? [device newBufferWithLength:bytes options:shared] : nil;
    if (bytes && !b.storage) fail("Failed to allocate geometry");
    if (src && bytes) std::memcpy(b.storage.contents, src, bytes);
    b.used = 0;
}

void StreamPool::replace(id<MTLDevice> device, Data& data, uint64_t completed)
{
    // The encoder retains every buffer it references. Replace the oldest
    // entry if both are still busy, without waiting or writing into either.
    Entry* slot = &retired.front();
    Buffer next = nil;
    for (auto& entry : retired)
    {
        if (entry.lastUse <= completed && entry.storage.length == data.length)
        {
            next = entry.storage;
            slot = &entry;
            break;
        }
        if (entry.lastUse < slot->lastUse) slot = &entry;
    }
    if (!next) next = [device newBufferWithLength:data.length options:shared];
    if (!next) fail("Failed to allocate stream geometry");
    slot->storage = data.storage;
    slot->lastUse = data.used;
    data.storage = next;
    data.used = 0;
}

void* Driver::map(GLenum target, size_t offset, size_t length, GLbitfield access)
{
    auto& b = buffers[boundBuffer(target)];
    if (access & GL_MAP_WRITE_BIT) b.patches.clear();
    if (offset > b.length || length > b.length - offset)
        fail("Stream upload out of bounds");
    // The stream allocator appends disjoint ranges. At a wrap, the previous
    // allocation may still be read by several encoded draw calls.
    if (access & GL_MAP_INVALIDATE_BUFFER_BIT)
    {
        const auto completed = complete->last.load(std::memory_order_acquire);
        if (b.used > completed)
        {
            // IndexStreamBuffer uploads through COPY_WRITE on macOS to
            // avoid changing the active VAO. Bound retained storage to 9 MiB.
            const bool writeOnly = (access & GL_MAP_WRITE_BIT) && !(access & GL_MAP_READ_BIT) && b.length;
            if (writeOnly && target == GL_ARRAY_BUFFER && b.length <= 4 * 1024 * 1024)
                vertexPool.replace(device, b, completed);
            else if (writeOnly && target == GL_COPY_WRITE_BUFFER && b.length <= 512 * 1024)
                indexPool.replace(device, b, completed);
            else
                data(target, b.length, nullptr);
        }
    }
    return static_cast<uint8_t*>(b.storage.contents) + offset;
}

GLuint& TextureUnit::binding(GLenum target)
{
    if (target >= GL_TEXTURE_CUBE_MAP_POSITIVE_X && target <= GL_TEXTURE_CUBE_MAP_NEGATIVE_Z)
        return cube;
    switch (target)
    {
    case GL_SAMPLER_CUBE: case GL_TEXTURE_CUBE_MAP: return cube;
    case GL_SAMPLER_3D: case GL_TEXTURE_3D: return d3;
    case GL_SAMPLER_2D_MULTISAMPLE: case GL_TEXTURE_2D_MULTISAMPLE: return multisample;
    case GL_SAMPLER_2D: case GL_SAMPLER_2D_SHADOW: case GL_TEXTURE_2D: return d2;
    default: fail("Unknown texture binding");
    }
}

GLuint& Driver::boundTexture(GLenum target) { return units.at(activeUnit).binding(target); }

namespace
{
struct Format
{
    MTLPixelFormat pixel;
    int bytes;
    bool compressed = false;
    bool depth = false;
};

Format formatFor(GLenum type)
{
    switch (type)
    {
    case GL_R8: return {MTLPixelFormatR8Unorm, 1};
    case GL_RG8: return {MTLPixelFormatRG8Unorm, 2};
    case GL_RGB565: case GL_RGB5_A1: case GL_RGBA4:
    case GL_RGB8: case GL_RGBA8: case GL_RGBA: case GL_RGB: return {MTLPixelFormatRGBA8Unorm, 4};
    case GL_SRGB8_ALPHA8: return {MTLPixelFormatRGBA8Unorm_sRGB, 4};
    case GL_R16: return {MTLPixelFormatR16Unorm, 2};
    case GL_RG16: return {MTLPixelFormatRG16Unorm, 4};
    case GL_RGBA16: return {MTLPixelFormatRGBA16Unorm, 8};
    case GL_R16F: return {MTLPixelFormatR16Float, 2};
    case GL_RG16F: return {MTLPixelFormatRG16Float, 4};
    case GL_RGBA16F: return {MTLPixelFormatRGBA16Float, 8};
    case GL_R32F: return {MTLPixelFormatR32Float, 4};
    case GL_RGBA32F: return {MTLPixelFormatRGBA32Float, 16};
    case GL_DEPTH24_STENCIL8: return {MTLPixelFormatDepth32Float_Stencil8, 8, false, true};
    case GL_DEPTH_COMPONENT32F: return {MTLPixelFormatDepth32Float, 4, false, true};
    case GL_COMPRESSED_RGB_S3TC_DXT1_EXT:
    case GL_COMPRESSED_RGBA_S3TC_DXT1_EXT: return {MTLPixelFormatBC1_RGBA, 8, true};
    case GL_COMPRESSED_RGBA_S3TC_DXT3_EXT: return {MTLPixelFormatBC2_RGBA, 16, true};
    case GL_COMPRESSED_RGBA_S3TC_DXT5_EXT: return {MTLPixelFormatBC3_RGBA, 16, true};
    case GL_COMPRESSED_RED_RGTC1: return {MTLPixelFormatBC4_RUnorm, 8, true};
    case GL_COMPRESSED_RG_RGTC2: return {MTLPixelFormatBC5_RGUnorm, 16, true};
    case GL_COMPRESSED_RGBA_BPTC_UNORM: return {MTLPixelFormatBC7_RGBAUnorm, 16, true};
    case GL_COMPRESSED_SRGB_S3TC_DXT1_EXT:
    case GL_COMPRESSED_SRGB_ALPHA_S3TC_DXT1_EXT: return {MTLPixelFormatBC1_RGBA_sRGB, 8, true};
    case GL_COMPRESSED_SRGB_ALPHA_S3TC_DXT3_EXT: return {MTLPixelFormatBC2_RGBA_sRGB, 16, true};
    case GL_COMPRESSED_SRGB_ALPHA_S3TC_DXT5_EXT: return {MTLPixelFormatBC3_RGBA_sRGB, 16, true};
    default:
        std::fprintf(stderr, "! Unsupported image format 0x%x\n", type);
        fail("Unknown image format");
    }
}

MTLTextureSwizzle channel(GLint ch)
{
    switch (ch)
    {
    case GL_ZERO: return MTLTextureSwizzleZero;
    case GL_ONE: return MTLTextureSwizzleOne;
    case GL_RED: return MTLTextureSwizzleRed;
    case GL_GREEN: return MTLTextureSwizzleGreen;
    case GL_BLUE: return MTLTextureSwizzleBlue;
    case GL_ALPHA: return MTLTextureSwizzleAlpha;
    default: fail("Unknown image swizzle");
    }
}
} // namespace

void Driver::allocateTexture(GLenum target, unsigned levels, GLenum format, int w, int h, int d, int samples)
{
    @autoreleasepool
    {
        auto& t = texture(target);
        t.format = format;
        t.depthFrame = 0;
        t.used = 0;
        auto f = formatFor(format);
        auto desc = [MTLTextureDescriptor new];
        desc.textureType = target == GL_TEXTURE_3D ? MTLTextureType3D :
            (target == GL_TEXTURE_CUBE_MAP ? MTLTextureTypeCube :
                (samples > 1 ? MTLTextureType2DMultisample : MTLTextureType2D));
        desc.width = w;
        desc.height = h;
        desc.depth = d;
        desc.mipmapLevelCount = levels;
        desc.pixelFormat = f.pixel;
        desc.sampleCount = samples;
        desc.storageMode = f.depth || samples > 1 || t.target ? MTLStorageModePrivate : MTLStorageModeShared;
        desc.usage = MTLTextureUsageShaderRead;
        if (f.depth || t.target || samples > 1)
            desc.usage |= MTLTextureUsageRenderTarget;
        auto& sw = t.channels;
        if (format == GL_COMPRESSED_RGB_S3TC_DXT1_EXT) sw[3] = GL_ONE;
        desc.swizzle = MTLTextureSwizzleChannelsMake(channel(sw[0]), channel(sw[1]), channel(sw[2]), channel(sw[3]));
        t.image = [device newTextureWithDescriptor:desc];
        if (!t.image)
        {
            std::fprintf(stderr,"! Metal texture 0x%x %dx%dx%d levels %u\n", format,w,h,d,levels);
            fail("Image allocation");
        }
    }
}

void Driver::uploadTexture(GLenum target, int level, int x, int y, int z, int w, int h, int d,
    GLenum format, GLenum type, const void* pixels, size_t compressed)
{
    auto& t = texture(target);
    auto f = formatFor(t.format);
    const auto slice = target >= GL_TEXTURE_CUBE_MAP_POSITIVE_X && target <= GL_TEXTURE_CUBE_MAP_NEGATIVE_Z ?
        target - GL_TEXTURE_CUBE_MAP_POSITIVE_X : 0u;
    if (pixelBuffer)
        pixels = static_cast<uint8_t*>(buffers[pixelBuffer].storage.contents) + uintptr_t(pixels);
    if (!pixels) return;
    size_t row = (f.compressed ? (w+3)/4 : w) * f.bytes;
    size_t span = row * (f.compressed ? (h+3)/4 : h);
    if (f.compressed && compressed != span * d)
        fail("Invalid compressed mip size");
    std::vector<uint8_t> converted;
    if (t.format == GL_RGB565 || t.format == GL_RGB5_A1 || t.format == GL_RGBA4)
    {
        const int bits = t.format == GL_RGBA4 ? 4 : 5;
        const int green = t.format == GL_RGB565 ? 6 : bits;
        const int alpha = 16 - bits*2 - green;
        const bool reversed = type == GL_UNSIGNED_SHORT_5_6_5_REV ||
            type == GL_UNSIGNED_SHORT_1_5_5_5_REV || type == GL_UNSIGNED_SHORT_4_4_4_4_REV;
        const auto* src = static_cast<const uint8_t*>(pixels);
        converted.resize(span*d);
        for (size_t i = 0; i < converted.size(); i += 4, src += 2)
        {
            const unsigned pixel = src[0] + (unsigned(src[1]) << 8);
            auto part = [&](unsigned offset, unsigned width) {
                const auto mask = (1u << width) - 1;
                return (((pixel >> (reversed ? offset : 16-offset-width)) & mask)*255 + mask/2)/mask;
            };
            converted[i] = part(0,bits);
            converted[i+1] = part(bits,green);
            converted[i+2] = part(bits+green,bits);
            converted[i+3] = alpha ? part(16-alpha,alpha) : 255;
        }
        pixels = converted.data();
    }
    else if (format == GL_BGRA || format == GL_BGR || format == GL_RGB)
    {
        if (f.bytes != 4) fail("Unhandled color layout");
        const int step = format == GL_BGRA ? 4 : 3;
        auto* src = static_cast<const uint8_t*>(pixels);
        converted.resize(span * d);
        for (size_t i = 0; i < converted.size(); i += 4, src += step)
        {
            converted[i] = src[format == GL_RGB ? 0 : 2];
            converted[i+1] = src[1];
            converted[i+2] = src[format == GL_RGB ? 2 : 0];
            converted[i+3] = step == 4 ? src[3] : 255;
        }
        pixels = converted.data();
    }
    // Cutscenes can update the same image while the GPU is still displaying
    // an earlier frame. Sequence those writes on the queue, including subrects.
    if (t.used > complete->last.load(std::memory_order_acquire) || t.image.storageMode == MTLStorageModePrivate)
    {
        @autoreleasepool
        {
            end();
            begin();
            auto staging = [device newBufferWithBytes:pixels length:span * d options:shared];
            if (!staging) fail("Texture staging allocation");
            auto copy = [cmd blitCommandEncoder];
            [copy copyFromBuffer:staging sourceOffset:0 sourceBytesPerRow:row
                sourceBytesPerImage:(target == GL_TEXTURE_3D ? span : 0) sourceSize:MTLSizeMake(w,h,d)
                toTexture:t.image destinationSlice:slice destinationLevel:level destinationOrigin:MTLOriginMake(x,y,z)];
            [copy endEncoding];
            t.used = serial;
        }
    }
    else
        [t.image replaceRegion:MTLRegionMake3D(x,y,z,w,h,d) mipmapLevel:level slice:slice withBytes:pixels
            bytesPerRow:row bytesPerImage:(target == GL_TEXTURE_3D ? span : 0)];
}

MTLVertexFormat attribute(GLenum type, int n, bool norm)
{
    if (n < 1 || n > 4) fail("Unexpected vertex width");
    const auto format = [n](MTLVertexFormat first) { return MTLVertexFormat(first + n - 2); };
    switch (type)
    {
    case GL_FLOAT: return n == 1 ? MTLVertexFormatFloat : format(MTLVertexFormatFloat2);
    case GL_HALF_FLOAT: return format(MTLVertexFormatHalf2);
    case GL_UNSIGNED_BYTE: return format(norm ? MTLVertexFormatUChar2Normalized : MTLVertexFormatUChar2);
    case GL_SHORT: return format(norm ? MTLVertexFormatShort2Normalized : MTLVertexFormatShort2);
    case GL_UNSIGNED_SHORT: return format(norm ? MTLVertexFormatUShort2Normalized : MTLVertexFormatUShort2);
    case GL_INT_2_10_10_10_REV: return MTLVertexFormatInt1010102Normalized;
    default: fail("Unexpected vertex format");
    }
}
} // namespace xrmetal
