#include "MacPresentation.h"
#include <cassert>
#include <cmath>
#include <cstdio>

int main(int argc, char** argv)
{
    assert(argc == 2);
    setenv("OPENXRAY_FIXED_4K", argv[1], 1);
    const bool fixed = argv[1][0] == '1';
    assert(MacPresentation::fixed4K() == fixed);
    for (const auto& size : {std::pair{3024, 1964}, {1512, 982}, {3840, 2160}, {1280, 720},
                              {2560, 1440}, {3440, 1440}, {900, 1600}, {1153, 771}, {1, 1}})
    {
        const auto [w, h] = size;
        const auto r = MacPresentation::viewport(w, h);
        assert(r.x >= 0 && r.y >= 0 && r.w > 0 && r.h > 0);
        assert(std::abs(2 * r.x + r.w - w) <= 1 && std::abs(2 * r.y + r.h - h) <= 1);
        assert(r.w == w || r.h == h);
        if (!fixed || w * 9 == h * 16)
            assert(r.x == 0 && r.y == 0 && r.w == w && r.h == h);
        else
            assert(std::abs(r.w * 9 - r.h * 16) <= 8);
    }
    const auto retina = MacPresentation::viewport(3024, 1964);
    const auto points = MacPresentation::viewport(1512, 982);
    assert(retina.h == (fixed ? 1701 : 1964));
    for (int i = 0; i <= 100; ++i)
    {
        const float t = i / 100.f;
        const int y = points.pointY(t);
        const int x = points.pointX(t);
        assert(std::abs(2.f * x - (retina.x + t * retina.w)) <= 2.01f);
        assert(x >= points.x && x < points.x + points.w && y >= points.y && y < points.y + points.h);
        const float mapped = float(y - points.y) / points.h;
        assert(std::abs(mapped - t) <= 1.01f / points.h);
        assert(std::abs(2.f * y - (retina.y + t * retina.h)) <= 2.01f);
    }
    std::puts(fixed ? "Fixed UHD presentation and pointer mapping passed" : "Original display scaling passed");
}
