// Compare the actual visibility packer with a fresh pack on every frame.
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <random>
#include <vector>

using u32 = unsigned;
template <class T> using xr_vector = std::vector<T>;
static size_t writes;

struct Fvector
{
    float x, y, z;
};

struct Fsphere
{
    Fvector P;
    float R;
};
static unsigned sphereChecks;

struct Fvector4
{
    float x, y, z, w;
    void set(float a, float b, float c, float d)
    {
        *this = { a, b, c, d };
        ++writes;
    }
};

struct Fbox
{
    Fvector vMin, vMax;
    void invalidate()
    {
        vMin = { 1e9f, 1e9f, 1e9f };
        vMax = { -1e9f, -1e9f, -1e9f };
    }
    void get_CD(Fvector& center, Fvector& extent) const
    {
        center = { .15f, -.3f, .7f };
        extent = { .8f, 1.4f, .9f };
    }
};

struct CDetailManager
{
    struct SlotItem
    {
        struct { float _11, _12, _13, _21, _22, _23, _31, _32, _33, _41, _42, _43; } mRotY;
        float scale_calculated, c_sun, c_hemi;
    };
#include "detail-list.inl"
    struct VisibleItems
    {
        SlotItemVec* items;
        const Fsphere* sphere{};
        u32 rowOffset{}, rowCount{};
        Fbox modelBounds{};
        float windHeight{};
        bool intersects(const Fsphere* bounds) const
        {
            ++sphereChecks;
            const auto x = sphere->P.x - bounds->P.x, y = sphere->P.y - bounds->P.y, z = sphere->P.z - bounds->P.z;
            const auto r = sphere->R + bounds->R;
            return x * x + y * y + z * z < r * r;
        }
    };
    struct Object { Fbox bv_bb; } object{};
    std::vector<Object*> objects;
    using vis_list = xr_vector<xr_vector<VisibleItems>>;
#include "detail-light.inl"
    vis_list m_visibles[3], macPreviousLists[3];
    xr_vector<Fvector4> macDetailRows, macPreviousRows;

    CDetailManager()
    {
        objects.resize(11, &object);
        for (auto& wind : m_visibles) wind.resize(objects.size());
        for (auto& wind : macPreviousLists) wind.resize(objects.size());
    }

    void begin()
    {
#include "detail-begin.inl"
    }
    void packMacDetails();
};

#include "detail-pack.inl"

void testPointLights()
{
    CDetailManager manager;
    const Fsphere slots[] = {{{0, 0, 0}, 1}, {{14, 0, 0}, 1}, {{1, 0, 1}, 1}};
    CDetailManager::vis_list list(2);
    list[0] = {{nullptr, slots, 0, 4}, {nullptr, slots + 1, 4, 12}, {nullptr, slots + 2, 16, 32}};
    Fsphere light{{.25f, .125f, .5f}, 3};
    for (int frame = 0; frame < 2; ++frame)
    {
        manager.packMacDetails();
        sphereChecks = 0;
        for (auto& wind : manager.macLightSlots)
        {
            assert(!wind.valid);
            for (int face = 0; face < 6; ++face)
            {
                const auto& result = wind.select(list, light);
                assert(result.size() == 2 && result[0].size() == 2 && result[1].empty());
                assert(result[0][0].rowOffset == 0 && result[0][1].rowOffset == 16);
            }
        }
        assert(sphereChecks == 9);
    }
    auto& wind = manager.macLightSlots[0];
    for (auto* parameter : {&light.P.x, &light.P.y, &light.P.z, &light.R})
    {
        const auto count = sphereChecks;
        *parameter = std::nextafter(*parameter, 1.f);
        wind.select(list, light);
        assert(sphereChecks == count + 3);
    }
    light.P.x = 14;
    const auto& moved = wind.select(list, light);
    assert(moved[0].size() == 1 && moved[0].front().rowOffset == 4);
    light.R = 15;
    assert(wind.select(list, light)[0].size() == 3);
    manager.packMacDetails();
    list[0].clear();
    assert(wind.select(list, light)[0].empty());
}

int main()
{
    testPointLights();
    using Manager = CDetailManager;
    constexpr u32 slots = 319;
    Manager reused, fresh;
    struct Tile
    {
        std::vector<Manager::SlotItem> plants;
        Manager::SlotItemVec items, reference;
        u32 model, wind;
    };
    std::vector<Tile> tiles(slots);
    std::array<u32, slots> order;
    for (u32 i = 0; i < slots; ++i) order[i] = i;
    std::mt19937 rnd(0xa3f120);
    const auto value = [&]() { return (int(rnd() % 10000) - 5000) * .001f; };
    size_t total = 0, skipped = 0;
    for (unsigned frame = 0; frame < 360; ++frame)
    {
        reused.begin();
        fresh.begin();
        std::shuffle(order.begin(), order.end(), rnd);
        const bool empty = frame % 127 == 126;
        for (u32 index : order)
        {
            auto& tile = tiles[index];
            // Recycle a slot, or update its fade without changing list length.
            const bool recycle = frame == 0 || rnd() % 37 == 0;
            if (recycle || rnd() % 12 == 0)
            {
                tile.items.clear();
                tile.reference.clear();
                if (recycle)
                {
                    tile.model = rnd() % fresh.objects.size();
                    tile.wind = rnd() % 3;
                    tile.plants.resize(1 + rnd() % 39);
                }
                for (auto& p : tile.plants)
                {
                    p.mRotY = { value(), value(), value(), value(), value(), value(),
                        value(), value(), value(), value(), value(), value() };
                    p.scale_calculated = value();
                    p.c_sun = value();
                    p.c_hemi = value();
                    tile.items.push_back(&p);
                    tile.reference.push_back(&p);
                }
            }
            if (empty || rnd() % 5 == 0) continue;
            tile.reference.previousIndex = ~0u;
            fresh.m_visibles[tile.wind][tile.model].push_back({ &tile.reference });
            reused.m_visibles[tile.wind][tile.model].push_back({ &tile.items });
        }
        writes = 0;
        fresh.packMacDetails();
        assert(writes == fresh.macDetailRows.size());
        total += writes;
        writes = 0;
        reused.packMacDetails();
        const auto count = fresh.macDetailRows.size();
        assert(writes <= count && reused.macDetailRows.size() == count);
        skipped += count - writes;
        if (count)
            assert(std::memcmp(fresh.macDetailRows.data(), reused.macDetailRows.data(), count * sizeof(Fvector4)) == 0);
        for (unsigned wind = 0; wind != 3; ++wind)
            for (size_t id = 0; id < fresh.objects.size(); ++id)
            {
                const auto& a = fresh.m_visibles[wind][id];
                const auto& b = reused.m_visibles[wind][id];
                assert(a.size() == b.size());
                for (size_t j = 0; j < a.size(); ++j)
                {
                    assert(a[j].rowOffset == b[j].rowOffset && a[j].rowCount == b[j].rowCount);
                    assert(a[j].windHeight == b[j].windHeight);
                    assert(std::memcmp(&a[j].modelBounds, &b[j].modelBounds, sizeof(Fbox)) == 0);
                }
            }
    }
    assert(skipped > total / 2);
    std::printf("Vegetation history passed (%zu of %zu rows reused, matching bounds and wind)\n", skipped, total);
}
