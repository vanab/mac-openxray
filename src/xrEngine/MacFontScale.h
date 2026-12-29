#pragma once

#include <algorithm>

// Match the 1920x1080 layout without scaling twice on ultra-wide displays.
constexpr float MacFontScale(unsigned width, unsigned height)
{
    return std::clamp(std::min(float(width) / 1920.f, float(height) / 1080.f), 1.f, 2.f);
}
