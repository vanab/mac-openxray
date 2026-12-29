// Compile the shipping cache shift, scheduling and slot recycling code
// against a small grid with the same system scheduler as the game.
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <dispatch/dispatch.h>
#include <vector>

#define XR_PLATFORM_APPLE 1
#define USE_OGL 1
#define ZoneScoped
#define VERIFY(x) assert(x)
using u32 = unsigned;
template<class T> using xr_vector = std::vector<T>;
using BOOL = bool;
constexpr u32 dm_size = 4, dm_cache_line = 2 * dm_size + 1;
constexpr u32 dm_cache_size = dm_cache_line * dm_cache_line;
constexpr u32 dm_obj_in_slot = 4;
constexpr float dm_slot_size = 2.f, EPS_L = .001f;
enum { stReady, stPending };

struct Fvector
{
    float x = 0, y = 0, z = 0;
    void set(float a, float b, float c) { x = a; y = b; z = c; }
};
struct Box
{
    Fvector vMin, vMax;
    void grow(float) {}
};
struct DetailSlot
{
    enum { ID_Empty = 63 };
    int id0 = 1, id1 = 2, id2 = 3, id3 = 4;
    float r_ybase() const { return 0; }
    float r_yheight() const { return 2; }
    u32 r_id(u32 i) const { return i; }
};
struct Part
{
    u32 id = 0;
    std::vector<int> items;
    std::vector<int*> r_items[3];
};
struct Slot
{
    u32 type = stReady, frame = 0;
    bool empty = false;
    int sx = 0, sz = 0;
    struct { Box box; void clear() { box = {}; } } vis;
    Part G[dm_obj_in_slot];
};
struct CDetailManager
{
    DetailSlot source;
    Slot pool[dm_cache_size];
    Slot* cache[dm_cache_line][dm_cache_line]{};
    std::vector<Slot*> cache_task;
    int cache_cx = 0, cache_cz = 0;
    unsigned queries = 0;
    bool refreshBounds = false;
    DetailSlot& QueryDB(int, int) { ++queries; return source; }
    int cg2w_X(int x) const { return cache_cx + x - int(dm_size); }
    int cg2w_Z(int z) const { return cache_cz - z + int(dm_size); }
    void cache_Task(int x, int z, Slot* s);
    BOOL cache_Validate();
    void cache_Update(int x, int z, Fvector& view);
    void cache_Decompress(Slot* s)
    {
        assert(s->type == stPending && !s->frame);
        for (auto& part : s->G)
        {
            assert(part.items.empty());
            for (auto& list : part.r_items) assert(list.empty());
            part.items.push_back(s->sx + 1000 * s->sz);
            part.r_items[1].push_back(&part.items[0]);
        }
        s->type = stReady;
        s->frame = 17;
    }
};

#include "detail-grid.inl"

static void checkGrid(int startX, int startZ)
{
    CDetailManager grid;
    Fvector eye;
    for (u32 z = 0; z < dm_cache_line; ++z)
        for (u32 x = 0; x < dm_cache_line; ++x)
        {
            auto* tile = &grid.pool[z * dm_cache_line + x];
            grid.cache[z][x] = tile;
            grid.cache_Task(x, z, tile);
        }
    assert(grid.queries == dm_cache_size && grid.cache_task.size() == dm_cache_size);
    auto check = [&](int x, int z, unsigned expected, bool initial = false)
    {
        std::array<Slot*, dm_cache_size> retained{};
        for (auto& tile : grid.pool)
        {
            if (tile.type != stReady) continue;
            const int column = tile.sx - x + int(dm_size);
            const int row = z + int(dm_size) - tile.sz;
            if (column >= 0 && column < int(dm_cache_line) && row >= 0 && row < int(dm_cache_line))
                retained[row * dm_cache_line + column] = &tile;
        }
        grid.queries = 0;
        grid.cache_Update(x, z, eye);
        assert(grid.cache_Validate());
        assert(grid.refreshBounds == (initial || expected != 0));
        assert(grid.cache_task.empty() && grid.queries == expected);
        for (u32 i = 0; i < retained.size(); ++i)
            if (retained[i]) assert(grid.cache[i / dm_cache_line][i % dm_cache_line] == retained[i]);
        for (auto& tile : grid.pool)
        {
            assert(tile.type == stReady);
            for (const auto& part : tile.G)
            {
                const auto& list = part.r_items[1];
                assert(list.size() == 1 && part.items.size() == 1);
                assert(list[0] == &part.items[0] && *list[0] == tile.sx + 1000 * tile.sz);
            }
        }
    };
    constexpr int side = int(dm_cache_line);
    const auto overlap = std::max(0, side - std::abs(startX)) * std::max(0, side - std::abs(startZ));
    check(startX, startZ, dm_cache_size - overlap, true);
    if (startX || startZ)
        return;
    check(1, 0, dm_cache_line);
    check(10, 1, dm_cache_size); // exactly one width
    check(-200, -300, dm_cache_size);
    check(-200, 170, dm_cache_size);
    check(-200, 169, dm_cache_line);
    check(-200, 169, 0);

    // Check both axes in both directions. The row and column exposed by a
    // diagonal move must not schedule their shared corner twice.
    for (int dz = -side; dz <= side; ++dz)
        for (int dx = -side; dx <= side; ++dx)
        {
            const auto reused = (side - std::abs(dx)) * (side - std::abs(dz));
            check(grid.cache_cx + dx, grid.cache_cz + dz, dm_cache_size - reused);
        }
}

int main()
{
    // The initial queue owns every slot even if the first eye position
    // moves the grid before a single one of those jobs has run.
    checkGrid(0, 0);
    checkGrid(-1, 3);
    checkGrid(34, -12);
    std::puts("Detail grid recycling, overlap and full jumps passed");
}
