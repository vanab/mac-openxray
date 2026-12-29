// Synthetic OGF vertices. No texture packs, NPC files or saves are needed.
#include "MacFace.h"
#include <cassert>
#include <cstdint>
#include <cstdio>

struct Vec
{
    float x = 0, y = 0, z = 0;
    void set(float a, float b, float c) { *this = {a, b, c}; }
};

#pragma pack(push, 2)
struct Vertex
{
    std::uint16_t matrix0 = 13, matrix1 = 10;
    Vec P{.06f, 1.7f, -.01f}, N{0, 0, 1}, T{1, 0, 0}, B{0, 1, 0};
    float w = .25f, u = .2f, v = .3f;
};
#pragma pack(pop)
static_assert(sizeof(Vertex) == 64);

static bool same(Vec a, Vec b) { return a.x == b.x && a.y == b.y && a.z == b.z; }

static void seams()
{
    Vertex a, near, far, wrong;
    near.P.y += .00027f;
    far.P.y += .00031f;
    wrong.P.y += .00002f;
    wrong.matrix0++;
    auto other = wrong;
    other.matrix0--;
    other.w += .1f;
    std::vector<Vertex> face{a, a}, clothes{wrong, far, other};
    MacFace::stitch(face, clothes);
    assert(same(face[0].P, a.P));
    clothes.push_back(near);
    MacFace::stitch(face, clothes);
    for (const auto& v : face)
    {
        assert(same(v.P, near.P) && same(v.N, a.N));
        assert(v.u == a.u && v.v == a.v && v.matrix0 == a.matrix0 && v.matrix1 == a.matrix1 && v.w == a.w);
    }
    auto closer = a;
    closer.P.y += .00014f;
    clothes.push_back(closer);
    face = {a};
    MacFace::stitch(face, clothes);
    assert(same(face.front().P, closer.P));
}

static void basis()
{
    Vertex a, b;
    a.N = {-.6f, 0, .8f};
    b.N = {.6f, 0, .8f};
    a.T = {1, 0, .1f};
    b.T = {1, .2f, -.1f};
    std::vector<Vertex> face{a, b};
    MacFace::smooth(face);
    assert(same(face[0].N, face[1].N) && same(face[0].T, face[1].T) && same(face[0].B, face[1].B));
    const auto n = MacFace::unit(face[0].N), t = MacFace::unit(face[0].T), bp = MacFace::unit(face[0].B);
    assert(n.z > .999f && std::abs(n.dot(t)) < 1e-6f && n.cross(t).dot(bp) > .999f);
    assert(MacFace::compare(face[0], a) == 0 && MacFace::compare(face[1], b) == 0);

    for (int test = 0; test < 6; ++test)
    {
        auto c = b;
        if (test == 0) c.P.z += .00001f;
        if (test == 1) c.u += .001f;
        if (test == 2) ++c.matrix1;
        if (test == 3) c.w += .01f;
        if (test == 4) c.N = {.6f, 0, -.8f};
        if (test == 5) c.N = {};
        face = {a, c};
        MacFace::smooth(face);
        assert(same(face[0].N, a.N) && same(face[1].N, c.N));
    }

    // Opposite handedness or zero tangent length must not flip a normal map.
    for (bool mirrored : {true, false})
    {
        auto left = a, right = b;
        if (mirrored) right.B.y = -1;
        else left.T = right.T = {};
        face = {left, right};
        MacFace::smooth(face);
        assert(same(face[0].T, left.T) && same(face[1].T, right.T));
        assert(same(face[0].B, left.B) && same(face[1].B, right.B));
    }
}

int main()
{
    assert(MacFace::skin(R"(act\act_stalker_face1)"));
    assert(MacFace::skin(R"(act\act_face_lebedev)"));
    assert(!MacFace::skin(R"(act\act_face_mask_03)"));
    assert(!MacFace::skin(R"(act\act_stalker_face1_bump)"));
    assert(!MacFace::skin(R"(act\act_stalker)"));
    assert(!MacFace::skin(R"(prop\prop_pribori_face_01)"));
    seams();
    basis();
    std::puts("Skinned face seams, UVs, weights and tangent frames passed");
}
