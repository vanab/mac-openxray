#pragma once

#include <cmath>
#include <cstdint>

// Matches the three rings and eight directions of gl/ssao.ps at high quality.
// The same jitter texel always produces the same offsets. Only their projection
// onto the screen depends on the current frame.
namespace MacSsao
{
inline constexpr unsigned TapCount = 24;
inline constexpr unsigned Pairs = TapCount / 2;

inline void generate(std::uint32_t rgba, float* dest)
{
    constexpr float radii[] = { 0.2f, 0.57735f, 0.81650f, 1.f };
    constexpr float angles[] = { 0.f, 0.7854f, 1.5708f, 2.3562f, 3.1416f, 3.9267f, 4.7124f, 5.4978f, 6.2832f };

    // OpenGL reads the first two bytes as UNORM8. Round the quotient once:
    // multiplying by a rounded 1/255 changes the subsequent fract sequence.
    float x = static_cast<float>(double(rgba & 255u) / 255.0);
    float y = static_cast<float>(double((rgba >> 8) & 255u) / 255.0);
    for (unsigned i = 0; i < TapCount; ++i)
    {
        x *= 31337.f;
        y *= 73313.f;
        x -= std::floor(x);
        y -= std::floor(y);
        const unsigned ring = i / 8;
        const unsigned dir = i % 8;
        const float r = radii[ring] * 1.3f * (1.f - x) + radii[ring + 1] * 1.3f * x;
        const float a = angles[dir] * (1.f - y) + angles[dir + 1] * y;
        dest[2 * i] = r * std::cos(a);
        dest[2 * i + 1] = r * std::sin(a);
    }
}
} // namespace MacSsao
