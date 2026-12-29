// Execute the shipping SSAO table generator and the tree submission code
// without a GPU, a game installation, or a saved game.
#include "MacSsao.h"
#include <algorithm>
#include <array>
#include <cassert>
#include <cstdio>
#include <functional>
#include <tuple>
#include <vector>

using u32 = std::uint32_t;

static void checkOffsets()
{
    static_assert(MacSsao::Pairs == 12 && MacSsao::TapCount == 24);
    constexpr float radius[] = { .2f, .57735f, .81650f, 1.f };
    constexpr float angle[] = { 0, .7854f, 1.5708f, 2.3562f, 3.1416f, 3.9267f, 4.7124f, 5.4978f, 6.2832f };
    // All possible RG seeds, including the values where x * (1/255) rounds
    // differently from a normalized GL texture read.
    for (u32 seed = 0; seed < 65536; ++seed)
    {
        float table[48];
        MacSsao::generate(seed | 0xffcc0000u, table);
        float x = (seed % 256) / 255.f, y = (seed / 256) / 255.f;
        unsigned pos = 0;
        for (unsigned ring = 0; ring < 3; ++ring)
        for (unsigned dir = 0; dir < 8; ++dir)
        {
            x = std::fmod(x * 31337.f, 1.f);
            y = std::fmod(y * 73313.f, 1.f);
            const double r = 1.3 * (radius[ring] + x * (radius[ring + 1] - radius[ring]));
            const double a = angle[dir] + y * (angle[dir + 1] - angle[dir]);
            assert(std::abs(table[pos++] - r * std::cos(a)) < 2e-6);
            assert(std::abs(table[pos++] - r * std::sin(a)) < 2e-6);
        }
    }
}

struct Fvector4
{
    float x, y, z, w;
    void set(float a, float b, float c, float d) { *this = {a, b, c, d}; }
};
struct Fmatrix
{
    float _11 = 1, _12 = 2, _13 = 3, _21 = 4, _22 = 5, _23 = 6;
    float _31 = 7, _32 = 8, _33 = 9, _41 = 0, _42 = 0, _43 = 0;
    void mul_43(const Fmatrix& view, const Fmatrix& model)
    {
        *this = model;
        _41 += view._41;
        _13 = view._13;
    }
};
struct SGeometry { int *dcl, vb{}, ib{}, vb_stride{}; };
void BindMacGeometry(int*, int, int, int) {}
struct CBackend;
struct FTreeVisual
{
    Fmatrix xform;
    struct Light { float hemi, sun; } c_scale{}, c_bias{};
    const Fmatrix& shadowTransform() const { return xform; }
    void Render(CBackend&, float, bool);
    void macInstanceRows(Fvector4*, const Fmatrix&) const;
};
constexpr float ps_r__Tree_SBC = 1.5f;
#include "tree-rows.inl"

struct CBackend
{
    struct
    {
        struct { u32 calls{}, verts{}, polys{}; } render;
        struct { struct { void add(u32) {} } s_flora; } r;
    } stat;
    struct
    {
        float id = -1;
        void set_m_xform(Fmatrix& m) { id = m._41; }
    } tree;
    Fmatrix view;
    std::vector<Fvector4> pending;
    void set_Geometry(SGeometry*) {}
    Fmatrix& get_xform_view() { return view; }
    void set_ca(int*, int offset, const Fvector4* data, u32 count)
    {
        assert(offset == 0);
        pending.assign(data, data + count);
    }
};
void FTreeVisual::Render(CBackend& cmd, float, bool) { cmd.tree.set_m_xform(xform); }

using GLushort = std::uint16_t;
constexpr int GL_TRIANGLES = 4, GL_UNSIGNED_SHORT = 0x1403;
static std::array<unsigned, 97> seen;
static void draw(CBackend& cmd, bool depth, int, u32 indices, int, const void* start, u32 n, u32 vertex)
{
    assert(n && n <= (depth ? 64 : 32));
    assert(cmd.pending.size() == (depth ? 3 * (n - 1) : 7 * n));
    for (u32 i = 0; i < n; ++i)
    {
        const auto* p = depth && !i ? nullptr : cmd.pending.data() + (depth ? (i - 1) * 3 : i * 7);
        const unsigned id = unsigned(p ? p[0].w : cmd.tree.id);
        assert(id < seen.size());
        ++seen[id];
        assert(vertex == (id == 95 ? 7 : 0));
        assert(indices == (id == 96 ? 27 : 30));
        assert(reinterpret_cast<std::uintptr_t>(start) == (id == 96 ? 6 : 0));
        if (!depth)
        {
            assert(p[0].y == 4 && p[1].z == 8 && p[2].x == 3);
            assert(p[3].w == id + 100 && p[5].x == -4);
            const float s = ps_r__Tree_SBC * 1.3333f;
            assert(p[6].x == s * id && p[6].y == s * (id + 1));
            assert(p[6].z == s * (id + 2) && p[6].w == s * (id + 3));
        }
    }
    cmd.pending.clear();
}
#define CHK_GL(expr) expr
#define glDrawElementsInstancedBaseVertex(...) draw(cmd, shadow, __VA_ARGS__)
#include "tree-submit.inl"

static void checkBatches(bool depth)
{
    CBackend cmd;
    cmd.view._41 = 100;
    cmd.view._13 = -4;
    int layout{};
    SGeometry geometry{ &layout };
    std::array<FTreeVisual, 97> instances;
    std::vector<ShadowDraw> draws;
    seen.fill(0);
    for (unsigned i = 0; i < instances.size(); ++i)
    {
        auto& tree = instances[i];
        const float id = float(i);
        tree.xform._41 = id;
        tree.c_scale = {id, id + 2};
        tree.c_bias = {id + 1, id + 3};
        draws.push_back({&geometry, &tree, i == 95 ? 7u : 0u, i == 96 ? 3u : 0u, 20u, i == 96 ? 9u : 10u});
    }
    std::swap(draws[0], draws[96]);
    assert(submit(cmd, draws, depth));
    for (unsigned count : seen)
        assert(count == 1);
    assert(cmd.stat.render.calls == (depth ? 4 : 5));
    assert(cmd.stat.render.verts == 97 * 20 && cmd.stat.render.polys == 969);
}

int main()
{
    checkOffsets();
    checkBatches(false);
    checkBatches(true);
    std::puts("SSAO offsets, tree transforms, lighting, LOD and instance limits passed");
}
