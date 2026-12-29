// Exercise the real caster fallback and plane extraction without a graphics context.
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

using u32 = uint32_t;
using std::size_t;
#define VERIFY(condition) ((void)0)
#include "frustum.inl"

struct Fmatrix
{
    float _11, _12, _13, _14, _21, _22, _23, _24;
    float _31, _32, _33, _34, _41, _42, _43, _44;
};
struct Plane
{
    struct Normal
    {
        float x, y, z;
        float magnitude() const { return std::sqrt(x*x + y*y + z*z); }
    } n;
    float d;
    void cache() {}
};
struct CFrustum
{
    Plane planes[FRUSTUM_MAXPLANES];
    size_t p_count;
    void CreateFromMatrix(Fmatrix&, u32);
    bool contains(float x, float y, float z) const
    {
        for (size_t j = 0; j < p_count; ++j)
        {
            const auto& p = planes[j];
            if (p.n.x * x + p.n.y * y + p.n.z * z + p.d > 0)
                return false;
        }
        return true;
    }
};
#include "planes.inl"

int main()
{
    const float widths[] = {20.f, 53.67f, 288.f};
    for (float angle : {0.f, 0.53f, 2.8f, 3.14159265f, -1.32f})
    {
        const float c = std::cos(angle), s = std::sin(angle);
        CFrustum cull_frustum[3]{};
        Fmatrix cull_xform[3]{};
        std::vector<Plane> cull_planes;
        for (int cascade_ind = 0; cascade_ind < 3; ++cascade_ind)
        {
            const float half = widths[cascade_ind] / 2.f;
            const float tx = -134.46f, ty = 2.88f, tz = -277.19f;
            cull_xform[cascade_ind] = {
                c/half, 0, -s, 0,
                0, 1/half, 0, 0,
                s/half, 0, c, 0,
                -(c*tx+s*tz)/half, -ty/half, 0, 1
            };
            auto update = [&] {
#include "fallback.inl"
            };
            update();
            auto& view = cull_frustum[cascade_ind];
            assert(view.p_count == 4);
            for (float depth : {-2000.f, -1.f, 0.f, 1.f, 2000.f})
                for (float dx : {-1.f, 0.f, 1.f})
                    for (float dy : {-1.f, 0.f, 1.f})
                        for (float edge : {half, half + .99f, half + 1.01f})
                        {
                            const bool inside = view.contains(tx+c*dx*edge-s*depth, ty+dy*edge, tz+s*dx*edge+c*depth);
                            assert(inside == ((dx == 0 && dy == 0) || edge <= half + 1.f));
                        }
            // Existing caster planes must survive a regular, non-parallel view.
            view.p_count = 1;
            view.planes[0] = {{1, 0, 0}, -7.f};
            cull_planes.push_back(view.planes[0]);
            update();
            assert(view.p_count == 1 && view.planes[0].d == -7.f);
            cull_planes.clear();
        }
    }
    puts("Sun cascades passed: rotated volumes, wind margin, unrestricted depth, normal views");
}
