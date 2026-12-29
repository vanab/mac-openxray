#include "Backend.h"

namespace xrmetal
{
namespace
{
// Keep the original shadow texture for sampling. This is only an index of
// regions for which *every* bilinear comparison has the same result.
constexpr size_t tableBytes = sunStride * sunStride * 2 * sizeof(float);
struct alignas(16) Projection
{
    float shadow[16]{};
    float view[4]{};
};

bool orthographic(const Projection& p, unsigned width, unsigned height)
{
    const auto& m = p.shadow;
    const auto& v = p.view;
    for (float x : m) if (!std::isfinite(x)) return false;
    for (float x : v) if (!std::isfinite(x)) return false;
    if (m[3] != 0 || m[7] != 0 || m[11] != 0 || m[15] != 1) return false;

    // Limit projected magnitudes for the round-off allowance in the kernel.
    // The pixel loop applies the bounds only for initial depth <= 1024 m.
    const auto x = std::max(std::abs(v[0]), std::abs(float(width) * v[2] - v[0]));
    const auto y = std::max(std::abs(v[1]), std::abs(float(height) * v[3] - v[1]));
    for (unsigned i = 0; i < 3; ++i)
    {
        const float slope = x * std::abs(m[i]) + y * std::abs(m[4+i]) + std::abs(m[8+i]);
        if (!(slope <= 0.012f) || std::abs(m[12+i]) > 2.f) return false;
    }
    return true;
}

NSString* const kernels = @R"MSL(
#include <metal_stdlib>
using namespace metal;
struct Projection
{
    float4x4 shadow;
    float4 view;
};

inline int2 origin(constant Projection& p)
{
    return int2(floor(p.shadow[3].xy * 4096.f)) - 512;
}

// 1024 square around the camera projection. An incomplete block can
// certify neither light nor shade.
kernel void reduceDepth(depth2d<float, access::read> src [[texture(0)]],
    device float2* blocks [[buffer(0)]], constant Projection& p [[buffer(2)]],
    uint2 pos [[thread_position_in_grid]])
{
    const int2 first = origin(p) + int2(pos) * 4;
    const uint index = pos.y * 256 + pos.x;
    if (any(first < 0) || any(first + 4 > 4096))
    {
        blocks[index] = float2(0, 1);
        return;
    }
    float lo = 1.f, hi = 0.f;
    for (int y = 0; y != 4; ++y)
        for (int x = 0; x != 4; ++x)
        {
            float value = src.read(uint2(first + int2(x, y)));
            lo = min(lo, value);
            hi = max(hi, value);
        }
    blocks[index] = float2(lo, hi);
}

// Split each tile's view frustum into 32 adjacent slabs. The two
// end faces bound all intermediate points under an affine transform.
inline float boundary(float k) { return .275f + k * (.236f + k * .012f); }

kernel void traceTiles(device const float2* blocks [[buffer(0)]],
    device float2* distances [[buffer(1)]], constant Projection& p [[buffer(2)]],
    uint2 pos [[thread_position_in_grid]], uint lane [[thread_index_in_simdgroup]])
{
    const uint2 tile = uint2(pos.x / 32u, pos.y);
    const float2 center = (float2(tile) + .5f) * 32.f;
    const float3 eye = p.shadow[3].xyz;
    const float3 dir = (p.shadow * float4(center * p.view.zw - p.view.xy, 1.f, 0.f)).xyz;
    const float3 extent = (abs(p.shadow[0].xyz * p.view.z) + abs(p.shadow[1].xyz * p.view.w)) * 16.5f;
    const float a = boundary(float(lane)), b = boundary(float(lane + 1));
    const float3 lo = eye + min((dir - extent) * a, (dir - extent) * b);
    const float3 hi = eye + max((dir + extent) * a, (dir + extent) * b);

    // Expand by two texels for the PCF footprint and floating-point
    // drift of the original 40-step march. Never extrapolate off the map.
    const float2 base = float2(origin(p));
    const int2 first = int2(floor((lo.xy * 4096.f - base - 2.f) * .25f));
    const int2 last  = int2(floor((hi.xy * 4096.f - base + 2.f) * .25f));
    bool valid = all(first >= 0) && all(last < 256) && all(first <= last) &&
        all(last - first < 21) && lo.z >= 0.f && hi.z <= 1.f;
    float2 range = float2(1.f, 0.f);
    if (valid)
        for (int y = first.y; y <= last.y; ++y)
            for (int x = first.x; x <= last.x; ++x)
            {
                const float2 t = blocks[y * 256 + x];
                range = float2(min(range.x, t.x), max(range.y, t.y));
            }

    valid = valid && range.x >= 0.f && range.y <= 1.f && range.x <= range.y;
    const bool dark = valid && lo.z > range.y + .0002f;
    const bool lit  = valid && hi.z < range.x - .0002f;
    // The first unresolved slab terminates the interval starting at the eye.
    const float2 stop = simd_min(float2(dark ? boundary(32.f) : a, lit ? boundary(32.f) : a));
    if (lane == 0)
        distances[tile.y * 256 + tile.x] = max(float2(.3f), stop - .01f);
}
)MSL";
} // namespace

void SunBounds::prepare(id<MTLDevice> device)
{
    if (fallback) return;
    static_assert(sunTile == 32 && sunStride == 256);
    fallback = [device newBufferWithLength:tableBytes options:shared];
    if (!fallback) fail("Missing sun bounds fallback");
    std::memset(fallback.contents, 0, tableBytes);
    NSError* error = nil;
    auto library = [device newLibraryWithSource:kernels options:nil error:&error];
    if (auto kernel = [library newFunctionWithName:@"reduceDepth"])
        reduce = [device newComputePipelineStateWithFunction:kernel error:&error];
    if (auto kernel = [library newFunctionWithName:@"traceTiles"])
        trace = [device newComputePipelineStateWithFunction:kernel error:&error];
    if (trace.threadExecutionWidth == 32 && trace.maxTotalThreadsPerThreadgroup >= 128 &&
        reduce.maxTotalThreadsPerThreadgroup >= 128)
    {
        blocks = [device newBufferWithLength:256 * 256 * 2 * sizeof(float) options:MTLResourceStorageModePrivate];
        tiles = [device newBufferWithLength:tableBytes options:MTLResourceStorageModePrivate];
        if (blocks && tiles) return;
    }
    std::fprintf(stderr, "* Metal using full sun march (%s)\n",
        error ? error.localizedDescription.UTF8String : "compute limits");
    trace = nil;
}

Buffer Driver::sunBounds(const Program& fragment)
{
    if (!sun.trace || viewport.originX != 0 || viewport.originY != 0 ||
        viewport.width < 1 || viewport.height < 1 || viewport.width > sunStride * sunTile ||
        viewport.height > sunStride * sunTile)
        return sun.fallback;

    const auto& uniforms = fragment.fn->meta.uniforms;
    Image map = nil, positions = nil;
    for (unsigned i = 0; i < fragment.imageCount; ++i)
    {
        const auto& u = uniforms[i];
        auto& unit = units.at(fragment.units[i]);
        const auto& t = textures[unit.binding(u.type)];
        if (u.name == "s_position" && u.type == GL_SAMPLER_2D)
            positions = t.image;
        if (u.name != "s_smap" || u.type != GL_SAMPLER_2D_SHADOW) continue;
        const auto& key = samplers[unit.sampler].key;
        // A sampler read also updates t.used. Only a depth attachment
        // cleared in this frame proves the contents are initialized.
        if (t.depthFrame != frame || key.mode != GL_COMPARE_REF_TO_TEXTURE ||
            key.func != GL_LEQUAL || key.anisotropy > 1)
            return sun.fallback;
        map = t.image;
    }
    if (map.pixelFormat != MTLPixelFormatDepth32Float || map.width != 4096 || map.height != 4096 ||
        map.mipmapLevelCount != 1 || positions.width != viewport.width || positions.height != viewport.height)
        return sun.fallback;

    Projection params{};
    bool matrix = false, viewParams = false;
    for (const auto& u : uniforms)
    {
        if (u.name == "m_shadow" && u.type == GL_FLOAT_MAT4)
        {
            std::memcpy(params.shadow, fragment.constants.data() + u.offset, sizeof(params.shadow));
            matrix = true;
        }
        if (u.name == "pos_decompression_params" && u.type == GL_FLOAT_VEC4)
        {
            std::memcpy(params.view, fragment.constants.data() + u.offset, sizeof(params.view));
            viewParams = true;
        }
    }
    if (!matrix || !viewParams || !orthographic(params, unsigned(positions.width), unsigned(positions.height)))
        return sun.fallback;

    // The two dependent dispatches share a serial compute encoder.
    // Tracked resources order the preceding depth store and the fragment reads.
    end();
    begin();
    @autoreleasepool
    {
        auto pass = [cmd computeCommandEncoder];
        if (!pass) return sun.fallback;
        [pass setComputePipelineState:sun.reduce];
        [pass setTexture:map atIndex:0];
        [pass setBuffer:sun.blocks offset:0 atIndex:0];
        [pass setBytes:&params length:sizeof(params) atIndex:2];
        [pass dispatchThreads:MTLSizeMake(256, 256, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];

        const NSUInteger columns = (positions.width + sunTile - 1) / sunTile;
        const NSUInteger rows = (positions.height + sunTile - 1) / sunTile;
        [pass setComputePipelineState:sun.trace];
        [pass setBuffer:sun.tiles offset:0 atIndex:1];
        [pass dispatchThreads:MTLSizeMake(columns * 32, rows, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [pass endEncoding];
    }
    return sun.tiles;
}
} // namespace xrmetal
