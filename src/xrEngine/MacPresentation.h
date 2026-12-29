#pragma once
#include <algorithm>
#include <cstdlib>
#include <cstring>

namespace MacPresentation
{
inline bool fixed4K()
{
    static const bool enabled = [] {
        const auto* value = std::getenv("OPENXRAY_FIXED_4K");
        return value && std::strcmp(value, "1") == 0;
    }();
    return enabled;
}

struct Rect
{
    int x, y, w, h;

    int pointX(float u) const { return x + std::clamp(int(u * w + .5f), 0, w - 1); }
    int pointY(float v) const { return y + std::clamp(int(v * h + .5f), 0, h - 1); }
};

// SDL input uses points. The final GL blit uses pixels. Fit both using
// the same aspect ratio and round to the nearest pixel on each surface.
inline Rect fit(int width, int height)
{
    const int w = std::min(width, (height * 16 + 4) / 9);
    const int h = std::min(height, (width * 9 + 8) / 16);
    return {(width - w) / 2, (height - h) / 2, w, h};
}

inline Rect viewport(int w, int h)
{
    return fixed4K() ? fit(w, h) : Rect{0, 0, w, h};
}
} // namespace MacPresentation
