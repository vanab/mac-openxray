#pragma once
#include <algorithm>

namespace MacStorm
{
template <class Frame>
inline bool rainyThunder(const Frame& frame)
{
    return frame.thunderbolt && frame.rain_density > 0.f;
}

// The engine switches bolt collections at the midpoint. Fade out the sun
// before the first possible flash, including when a cycle crosses midnight.
inline float cover(bool from, bool to, float weight)
{
    if (from == to)
        return from ? 1.f : 0.f;
    const float t = std::clamp(2.f * (to ? weight : 1.f - weight), 0.f, 1.f);
    return t * t * (3.f - 2.f * t);
}

template <class Color>
inline void tint(Color& color, float weight, float red, float green, float blue)
{
    color.x *= 1.f + (red - 1.f) * weight;
    color.y *= 1.f + (green - 1.f) * weight;
    color.z *= 1.f + (blue - 1.f) * weight;
}

template <class Mixer, class Frame>
inline void mix(Mixer& out, const Frame& a, const Frame& b, float weight, bool scripted)
{
    if (scripted)
        return;
    const float w = cover(rainyThunder(a), rainyThunder(b), weight);
    if (w == 0.f)
        return;

    out.m_fSunShaftsIntensity *= 1.f - w;
    if (w == 1.f)
        out.lens_flare = nullptr;

    tint(out.sun_color, w, .24f, .28f, .33f);
    tint(out.sky_color, w, .79f, .85f, .91f);
    tint(out.fog_color, w, .85f, .91f, .98f);
    // Retain diffuse fill for shaded faces. The original SoC renderer
    // also uses the sky itself for indirect light.
    tint(out.ambient, w, .98f, 1.f, 1.04f);
    tint(out.hemi_color, w, .98f, 1.f, 1.025f);
}

// Lightning reuses the directional sun light. Change its contribution to
// the scene without changing the bolt, timing, or sound.
struct Flash
{
    float sky, sun, fog;
};

template <class Color>
inline Flash flash(Color& light, bool storm, float sky, float sun, float fog)
{
    if (!storm)
        return { sky, sun, fog };
    tint(light, 1.f, .83f, .91f, 1.f);
    return { sky * .67f, sun * .34f, fog * .58f };
}
} // namespace MacStorm
