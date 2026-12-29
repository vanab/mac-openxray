#include "Backend.h"

namespace xrmetal
{
// The engine normally reuses one depth texture, interleaving a shadow
// pass and a light pass three times. Giving the first two projections
// private storage lets Metal keep the light accumulator on the tile.
bool beginSunCascades(unsigned texture)
{
    if (!hw || !texture) return false;
    auto& batch = hw->cascades;
    if (batch.name) fail("Sun cascades still active");
    const auto& target = hw->textures[texture];
    auto image = target.image;
    if (target.clear || image.pixelFormat != MTLPixelFormatDepth32Float ||
        image.textureType != MTLTextureType2D || image.width != 4096 || image.height != 4096 ||
        image.mipmapLevelCount != 1 || image.sampleCount != 1)
        return false;

    if (!batch.maps[0])
    {
        // Fall back to the serial path rather than putting pressure on
        // devices which have already used the recommended working set.
        constexpr NSUInteger extra = 2 * 4096 * 4096 * sizeof(float);
        const auto limit = hw->device.recommendedMaxWorkingSetSize;
        if (limit && hw->device.currentAllocatedSize + extra > limit) return false;
        @autoreleasepool
        {
            auto d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:image.pixelFormat
                width:image.width height:image.height mipmapped:NO];
            d.storageMode = MTLStorageModePrivate;
            d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
            auto nearMap = [hw->device newTextureWithDescriptor:d];
            auto middleMap = [hw->device newTextureWithDescriptor:d];
            if (!nearMap || !middleMap) return false;
            batch.maps[0] = nearMap;
            batch.maps[1] = middleMap;
        }
    }
    batch.maps[2] = image;
    batch.name = texture;
    batch.depth[2] = target.depthFrame;
    batch.step = 0;
    return true;
}

void selectSunCascade(unsigned i, bool writing)
{
    auto& batch = hw->cascades;
    if (!batch.name || i >= 3 || batch.step != i + (writing ? 0 : 3))
        fail("Invalid order of sun cascades");
    auto& t = hw->textures[batch.name];
    const unsigned old = (i + 2) % 3;
    if (t.image != batch.maps[old]) fail("Sun shadow target changed during rendering");

    // Finish writing before changing an attachment. In the lighting pass
    // only the sampled image changes. The binding cache tracks its address.
    if (writing || i == 0 || (hw->encoder && hw->attachments.depth == batch.name)) hw->end();
    if (t.clear) hw->flushClear(t);
    batch.depth[old] = t.depthFrame;
    t.image = batch.maps[i];
    t.depthFrame = writing && i != 2 ? 0 : batch.depth[i];
    if (++batch.step == 6)
    {
        // The far cascade stays in the engine's original texture so the
        // subsequent volumetric sun and local shadow passes see it too.
        batch.maps[2] = nil;
        batch.name = 0;
    }
}
} // namespace xrmetal
