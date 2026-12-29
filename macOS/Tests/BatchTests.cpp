// Use the renderer's actual packing, submission loops and LOD selection.
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <random>
#include <vector>

using u32 = uint32_t;
using GLint = int;
constexpr int GL_MAX_VERTEX_UNIFORM_COMPONENTS = 0x8B4A;
int limit;
void glGetIntegerv(int param, int* value) { assert(param == GL_MAX_VERTEX_UNIFORM_COMPONENTS); *value = limit; }
#define CHK_GL(expr) expr
#include "grass-rows.inl"

struct Row
{
    float x{}, y{}, z{}, w{};
    void set(float a, float b, float c, float d) { x = a; y = b; z = c; w = d; }
    bool operator==(const Row& b) const { return x == b.x && y == b.y && z == b.z && w == b.w; }
};
using Fvector4 = Row;
inline float _sqr(float x) { return x * x; }
struct Fvector
{
    float x, y, z;
    void set(float a, float b, float c) { x = a; y = b; z = c; }
    void add(Fvector v) { x += v.x; y += v.y; z += v.z; }
    void sub(Fvector v) { x -= v.x; y -= v.y; z -= v.z; }
    float distance_to_sqr(Fvector b) const { return _sqr(x-b.x) + _sqr(y-b.y) + _sqr(z-b.z); }
};
struct Fbox
{
    Fvector vMin, vMax;
    void invalidate() { vMin = {1e8f,1e8f,1e8f}; vMax = {-1e8f,-1e8f,-1e8f}; }
    void get_CD(Fvector& c, Fvector& d) const
    {
        d = {(vMax.x-vMin.x)/2, (vMax.y-vMin.y)/2, (vMax.z-vMin.z)/2};
        c = vMin;
        c.add(d);
    }
};
struct Fsphere { Fvector P; float R; };
constexpr int fcvNone = 0;
struct CFrustum
{
    Fvector normal;
    float d;
    u32 getMask() const { return 1; }
    int testAABB(const float* ptr, u32&) const
    {
        Fbox b;
        std::memcpy(&b, ptr, sizeof(b));
        return d + normal.x * (normal.x > 0 ? b.vMin.x : b.vMax.x)
            + normal.y * (normal.y > 0 ? b.vMin.y : b.vMax.y)
            + normal.z * (normal.z > 0 ? b.vMin.z : b.vMax.z) <= 0;
    }
};
struct Instance
{
    struct { float _11, _12, _13, _21, _22, _23, _31, _32, _33, _41, _42, _43; } mRotY;
    float scale_calculated, c_sun, c_hemi;
};
struct Items : std::vector<const Instance*>
{
    using std::vector<const Instance*>::vector;
    u32 previousIndex = ~0u;
};
struct Slot
{
    Items* items;
    bool casts;
    u32 rowOffset{}, rowCount{};
    Fbox modelBounds{};
    float windHeight{};
};
using Model = std::vector<Slot>;
struct CDetailManager
{
    using VisibleItems = Slot;
    struct Detail { Fbox bv_bb{{-.8f,-.2f,-1.f},{1.2f,1.7f,.5f}}; } mesh;
    Detail* objects[2] = {&mesh, &mesh};
    std::vector<Model> m_visibles[3];
    // This fixture deliberately repacks every instance, including values
    // edited in place. The history fixture exercises reuse and invalidation.
    std::array<Model, 2> macPreviousLists[3];
    std::vector<Row> macDetailRows, macPreviousRows;
    struct { bool valid = false; } macLightSlots[3];
    static u32 macBatchCapacity();
    void packMacDetails();

    void verify(bool shadowPass)
    {
        const u32 capacity = macBatchCapacity() * 4;
        std::vector<Row> rows(capacity);
        const auto contributes = [=](const Slot& s) { return !shadowPass || s.casts; };
        for (auto& wind : m_visibles)
        for (auto& vis : wind)
        {
            std::vector<Row> expected;
            for (const auto& slot : vis)
            {
                if (!contributes(slot))
                    continue;
                for (const auto* item : *slot.items)
                {
                    float s = item->scale_calculated;
                    expected.push_back({s, 4*s, 7*s, item->mRotY._41});
                    expected.push_back({2*s, 5*s, 8*s, 11});
                    expected.push_back({3*s, 6*s, 9*s, 12});
                    float sun = item->c_sun;
                    expected.push_back({sun, sun, sun, item->c_hemi});
                }
            }
            auto first = std::find_if(vis.begin(), vis.end(), contributes);
            if (first == vis.end())
                continue;
            size_t consumed = 0;
            auto submit = [&](const Row* data, u32 count) {
                assert(count && count % 4 == 0 && count <= capacity);
                assert(consumed % capacity == 0 && consumed + count <= expected.size());
                assert(std::equal(data, data + count, expected.begin() + consumed));
                consumed += count;
            };
            // The main-view path continues to the next material pass.
            for (int pass = 0; pass < 1; ++pass)
            {
#include "submit.inl"
            }
            assert(consumed == expected.size());
        }
    }
};
#include "details.inl"

static void checkGrassBounds()
{
    CDetailManager detail;
    std::mt19937 rng(358);
    auto sample = [&] { return std::uniform_real_distribution<float>(-1, 1)(rng); };
    Instance plant{};
    Items items{&plant};
    detail.m_visibles[1] = {{{&items, true}}};
    auto& slot = detail.m_visibles[1][0][0];
    for (int i = 0; i < 10000; ++i)
    {
        plant.mRotY = {sample(), sample(), sample(), sample(), sample(), sample(), sample(), sample(), sample(),
            1024*sample(), 50*sample(), 1024*sample()};
        plant.scale_calculated = 3*sample();
        detail.packMacDetails();
        const auto& box = detail.mesh.bv_bb;
        const float x = i & 1 ? box.vMin.x : box.vMax.x;
        const float y = i & 2 ? box.vMin.y : box.vMax.y;
        const float z = i & 4 ? box.vMin.z : box.vMax.z;
        auto transform = [&](Row r) { return r.x*x + r.y*y + r.z*z + r.w; };
        const auto& rows = detail.macDetailRows;
        Fvector v{transform(rows[0]), transform(rows[1]), transform(rows[2])};
        const Row wind{sample(), 0, sample(), 0};
        const bool animated = i % 3 != 0;
        if (animated)
        {
            const float sway = (v.y - rows[1].w) * (i & 8 ? 2 : -2);
            v.x += wind.x * sway;
            v.z += wind.z * sway;
        }
        // A vertex touching the face and the light radius must survive both tests.
        const Fvector n{sample(), sample(), sample()};
        const CFrustum face{n, -(n.x*v.x + n.y*v.y + n.z*v.z)};
        assert(macDetailCasts(slot, face, {v, 0}, wind, animated));
        assert(!macDetailCasts(slot, {{1,0,0}, 2000}, {v, 10}, wind, animated));
        assert(!macDetailCasts(slot, face, {{4000,0,0}, 10}, wind, animated));
    }
    items.clear();
    detail.packMacDetails();
    assert(!macDetailCasts(slot, {}, {}, {}, true));
    puts("Grass bounds passed: 10000 tilted transforms, wind extremes and local shadow boundaries");
}

int iFloor(float x) { return int(std::floor(x)); }
struct FSlideWindow {};
struct Range { unsigned count; FSlideWindow sw[5]; };
struct Progressive
{
    Range nSWI{5}, fastRange{3};
    Range* xSWI = &fastRange;
    bool m_fast = true;
    u32 last_lod = 0;
#include "range.inl"
};

int main()
{
    checkGrassBounds();
    CDetailManager detail;
    std::array<Instance, 590> instances;
    Items slots[5];
    for (unsigned i = 0; i < instances.size(); ++i)
    {
        instances[i] = {{1,2,3,4,5,6,7,8,9,float(i),11,12}, float(i % 5) / 2, float(i % 3) / 4, .75f};
        slots[i < 192 ? 0 : i < 215 ? 1 : i < 412 ? 2 : i < 413 ? 3 : 4].push_back(&instances[i]);
    }
    detail.m_visibles[0] = {{{&slots[0], true}}, {{&slots[1], false}}};
    detail.m_visibles[1] = {{{&slots[1], false}, {&slots[2], true}, {&slots[3], false}, {&slots[4], true}}};
    detail.m_visibles[2] = {{{&slots[3], true}}, {}};
    for (int components : {4096, 1024})
    {
        limit = components;
        assert(detail.macBatchCapacity() == (components == 4096 ? 192 : 61));
        detail.packMacDetails();
        detail.verify(false);
        detail.verify(true);
        detail.m_visibles[0].clear();
        instances[215].scale_calculated = 0;
    }
    Progressive model;
    for (unsigned i = 0; i <= 8; ++i)
    {
        float lod = 1.f - i / 8.f;
        assert(&model.macRange(lod, false) == &model.nSWI.sw[(i + 1) / 2]);
        assert(&model.macRange(lod, true) == &model.fastRange.sw[(i + 2) / 4]);
        assert(model.last_lod == (i + 1) / 2);
    }
    model.m_fast = false;
    assert(&model.macRange(.5f, true) == &model.nSWI.sw[2] && model.last_lod == 2);
    std::puts("Batch checks passed (grass rows, shadow filtering, capacity, progressive mesh LOD)");
}
