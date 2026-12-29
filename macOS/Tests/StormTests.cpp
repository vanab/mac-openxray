// Use the actual mixer helpers with small stand-ins for the two weather formats.
#include "MacStorm.h"
#include <cassert>
#include <cmath>
#include <cstdio>

struct Key
{
    bool thunderbolt;
    float rain_density;
};

struct Color
{
    float x = 1.f, y = 1.f, z = 1.f, w = .42f;
};

struct Frame
{
    Color sun_color, sky_color, fog_color, ambient, hemi_color;
    float m_fSunShaftsIntensity = .3f;
    const char* lens_flare = "sun";
};

static bool near(float a, float b)
{
    return std::abs(a - b) < 1e-6f;
}

int main()
{
    constexpr Key clear{false, 0.f}, rain{false, 1.f}, dry{true, 0.f}, storm{true, .85f};
    for (auto a : {clear, rain, dry})
    {
        for (auto b : {clear, rain, dry})
        {
            Frame frame;
            MacStorm::mix(frame, a, b, .5f, false);
            assert(frame.m_fSunShaftsIntensity == .3f && frame.lens_flare);
            assert(frame.sun_color.x == 1.f && frame.sky_color.x == 1.f);
        }
    }
    Frame effect;
    MacStorm::mix(effect, storm, storm, .5f, true);
    assert(effect.m_fSunShaftsIntensity == .3f && effect.lens_flare);
    assert(effect.sun_color.x == 1.f && effect.hemi_color.z == 1.f);

    float previous = .3f;
    for (int i = 0; i <= 1000; ++i)
    {
        const float t = i / 1000.f;
        Frame entering, leaving, inside;
        MacStorm::mix(entering, rain, storm, t, false);
        MacStorm::mix(leaving, storm, clear, 1.f - t, false);
        MacStorm::mix(inside, storm, storm, t, false);
        const float shafts = entering.m_fSunShaftsIntensity;
        assert(shafts >= 0.f && shafts <= previous && previous - shafts < .001f);
        assert(near(shafts, leaving.m_fSunShaftsIntensity));
        assert(inside.m_fSunShaftsIntensity == 0.f && !inside.lens_flare);
        assert(near(inside.sun_color.x, .24f) && near(inside.sun_color.z, .33f));
        assert(inside.sky_color.x < inside.sky_color.z && inside.sky_color.z < 1.f);
        assert(inside.ambient.y == 1.f && inside.hemi_color.w == .42f);
        if (i >= 500)
            assert(shafts == 0.f && !entering.lens_flare);
        if (i == 0)
            assert(shafts == .3f && entering.lens_flare);
        previous = shafts;
    }

    Color light;
    const auto dryFlash = MacStorm::flash(light, false, .1f, .9f, .15f);
    assert(dryFlash.sky == .1f && dryFlash.sun == .9f && dryFlash.fog == .15f && light.x == 1.f);
    const auto wetFlash = MacStorm::flash(light, true, .1f, .9f, .15f);
    assert(near(wetFlash.sky, .067f) && near(wetFlash.sun, .306f) && near(wetFlash.fog, .087f));
    assert(near(light.x, .83f) && near(light.y, .91f) && light.z == 1.f && light.w == .42f);
    std::puts("Storm transitions, diffuse fill, flares and lightning passed");
}
