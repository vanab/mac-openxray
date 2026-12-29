// The saved view and a ray aimed at the panel centre, in door-local space.
// Both were missed in the optimized Apple Silicon build.
#include <cmath>
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <initializer_list>

using u32 = std::uint32_t;
struct Fvector3
{
    float x, y, z;
    float& operator[](unsigned i) { return i == 0 ? x : i == 1 ? y : z; }
    // The pinned vector type exposes a reference even for a const argument.
    float& operator[](unsigned i) const { return const_cast<Fvector3&>(*this)[i]; }
};
using Fvector = Fvector3;
struct Box
{
    Fvector3 vMin, vMax;
#include "box.inl"
};

#define ICF inline
#define FALSE false
#include "spatial.inl"

void require(bool ok, const char* message)
{
    if (!ok)
    {
        std::fprintf(stderr, "Ray picking failed: %s\n", message);
        std::exit(1);
    }
}

// Keep inputs unknown to the optimizer, as they are for an in-game camera.
[[gnu::noinline]] void check(Box box, Fvector3 origin, Fvector3 direction, Box::ERP_Result expected)
{
    Fvector3 hit{}, spatialHit{};
    const auto result = box.Pick2(origin, direction, hit);
    require(result == expected, "door box");
    ray_t ray{};
    for (unsigned i = 0; i < 3; ++i)
    {
        ray.pos[i] = origin[i];
        ray.fwd_dir[i] = direction[i];
        ray.inv_dir[i] = direction[i] == 0.f ? 0.f : 1.f / direction[i];
    }
    const bool found = isect_fpu(box.vMin, box.vMax, ray, spatialHit);
    require(found == (expected != Box::rpNone), "spatial node");
    if (!found)
        return;
    bool onFace = false;
    for (unsigned i = 0; i < 3; ++i)
    {
        require(hit[i] >= box.vMin[i] && hit[i] <= box.vMax[i], "out of bounds");
        require(std::abs(spatialHit[i] - hit[i]) < 1e-5f, "inconsistent hit position");
        onFace |= hit[i] == box.vMin[i] || hit[i] == box.vMax[i];
        if (expected == Box::rpOriginInside)
            require(hit[i] == origin[i], "origin inside the box");
    }
    require(expected == Box::rpOriginInside || onFace, "no face hit");
}

int main()
{
    const Box door{{-.495753f, -.951085f, -.032782f}, {.495753f, .951085f, .032782f}};
    const Fvector3 eye{.072f, -.653f, -1.202f};
    check(door, eye, {-.358f, .334f, .872f}, Box::rpOriginOutside);
    check(door, eye, {-.059f, .428f, .902f}, Box::rpOriginOutside);
    check(door, eye, {.6f, .3f, .75f}, Box::rpNone);
    check(door, {}, {0.f, 0.f, 1.f}, Box::rpOriginInside);
    for (unsigned axis = 0; axis < 3; ++axis)
    {
        for (float sign : {-1.f, 1.f})
        {
            Fvector3 origin{}, dir{};
            origin[axis] = 2.f * sign;
            dir[axis] = -sign;
            check(door, origin, dir, Box::rpOriginOutside);
            dir[axis] = sign;
            check(door, origin, dir, Box::rpNone);
            dir[axis] = std::copysign(0.f, sign);
            dir[(axis + 1) % 3] = 1.f;
            check(door, origin, dir, Box::rpNone);
        }
    }
    std::puts("Ray picking passed for the Forester door, misses, signed zero, and all six faces.");
}
