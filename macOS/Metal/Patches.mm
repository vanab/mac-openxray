#include "Backend.h"

namespace xrmetal
{
namespace
{
bool needsHeight(Surface surface)
{
    return surface == Surface::height || surface == Surface::pnHeight;
}

// An index on a UV split is intentionally a different vertex. Smooth only
// manifold edges shared by two triangles in this particular material draw.
void prepare(id<MTLDevice> device, PatchGeometry& geometry, Buffer ib, size_t first, size_t count)
{
    const auto* indices = reinterpret_cast<const uint16_t*>(static_cast<const uint8_t*>(ib.contents) + first);
    if (first % 4)
        geometry.alignedIndices = [device newBufferWithBytes:indices length:count * 2 options:shared];
    auto key = [](uint16_t a, uint16_t b) -> uint32_t {
        return (uint32_t(std::min(a,b)) << 16) | std::max(a,b);
    };
    std::unordered_map<uint32_t, unsigned> occurrences;
    occurrences.reserve(count);
    for (size_t i = 0; i < count; i += 3)
        for (unsigned j = 0; j < 3; ++j)
            ++occurrences[key(indices[i+j], indices[i+(j+1)%3])];

    geometry.edges = [device newBufferWithLength:count / 3 options:shared];
    if (!geometry.edges || (first % 4 && !geometry.alignedIndices))
        fail("Patch allocation");
    auto* masks = static_cast<uint8_t*>(geometry.edges.contents);
    for (size_t i = 0; i < count; i += 3)
    {
        uint8_t mask = 0;
        for (unsigned j = 0; j < 3; ++j)
            if (occurrences.at(key(indices[i+j], indices[i+(j+1)%3])) == 2)
                mask |= 1u << j;
        masks[i/3] = mask;
    }
}
} // namespace

bool Driver::usePatches(const Program& vs, const Program& ps) const
{
    const auto& fn = *vs.fn;
    if (!ps.fn || (needsHeight(fn.meta.surface) && ps.fn->meta.heightIndex < 0))
        return false;
    // The translation of a skinned mesh is a useful distance bound. Avoid
    // applying it to world-space level geometry, whose pivot is the level origin.
    if (fn.worldViewOffset >= 0 && fn.meta.name.starts_with("deffer_model_"))
    {
        float position[3];
        std::memcpy(position, vs.constants.data() + fn.worldViewOffset + 48, sizeof(position));
        const float limit = fn.meta.surface == Surface::head ? 9.f : 21.f;
        if (position[0]*position[0] + position[1]*position[1] + position[2]*position[2] > limit*limit)
            return false;
    }
    return true;
}

void Driver::drawPatches(Program& vs, Program& ps, Data& ib, size_t first, size_t count)
{
    const auto surface = vs.fn->meta.surface;
    if (!patchFactors)
    {
        // Three equal outer factors give adjacent edges identical subdivisions.
        // Factor 3 also gives each patch an interior sample.
        static constexpr __fp16 factors[] = {3,3,3,3};
        static_assert(sizeof(factors) == sizeof(MTLTriangleTessellationFactorsHalf));
        patchFactors = [device newBufferWithBytes:factors length:sizeof(factors) options:shared];
        if (!patchFactors) fail("Patch factor allocation");
    }
    if (needsHeight(surface))
    {
        const size_t field = ps.fn->meta.heightIndex;
        auto& texture = textures[units.at(ps.units[field]).d2];
        __unsafe_unretained Image image = texture.image ? texture.image : dummy[0];
        [encoder setVertexTexture:image atIndex:0];
        encoded.vertex.images[0] = (__bridge const void*)image;
        heightTriangles += count/3;
    }
    if (surface == Surface::head) headTriangles += count/3;
    else if (surface != Surface::height) pnTriangles += count/3;

    auto& geometry = ib.patches[(uint64_t(first) << 32) | count];
    if (!geometry.edges) prepare(device, geometry, ib.storage, first, count);
    [encoder setVertexBuffer:geometry.edges offset:0 atIndex:3];
    [encoder setTessellationFactorBuffer:patchFactors offset:0 instanceStride:0];
    [encoder drawIndexedPatches:3 patchStart:0 patchCount:count/3 patchIndexBuffer:nil patchIndexBufferOffset:0
        controlPointIndexBuffer:geometry.alignedIndices ? geometry.alignedIndices : ib.storage
        controlPointIndexBufferOffset:geometry.alignedIndices ? 0 : first instanceCount:1 baseInstance:0];
}
} // namespace xrmetal
