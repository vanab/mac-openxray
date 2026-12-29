#pragma once
#include <cstdint>
#include <string>
#include <vector>

namespace xrmetal
{
// Same 64x64 jitter cells and 24 full-precision XY pairs as MacSsao::generate.
inline constexpr unsigned aoFloatCount = 64 * 64 * 24 * 2;
inline constexpr unsigned aoBufferIndex = 1; // Fragment slot 0 holds XRConstants.
inline constexpr unsigned sunBufferIndex = 2;
inline constexpr unsigned detailBufferIndex = 3; // Vertex slots 0..2 are constants, mesh and patches.
inline constexpr unsigned sunTile = 32, sunStride = 256;
enum class Surface : uint32_t { triangle, head, pn, height, pnHeight };
// Layout used by the engine's material constant table. No pointers into
// glslang or SPIRV-Cross survive compilation.
struct Uniform
{
    std::string name;
    uint32_t type = 0;
    uint32_t offset = 0, count = 1, stride = 0;
    int texture = -1, sampler = -1;
};
struct Material
{
    std::string name;
    std::string source;
    Surface surface = Surface::triangle;
    bool usesAoOffsets = false;
    bool usesSunBounds = false;
    bool usesDetailRows = false;
    int heightIndex = -1;
    std::vector<Uniform> uniforms;
    uint32_t bytes = 0, attributes = 0, outputs = 0;
};
Material translate(const std::string& src, bool vertex);
Surface surfaceType(const std::string& name);
bool addTessellation(Material& shader);
}
