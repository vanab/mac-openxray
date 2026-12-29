// A sector can change as the main scene and the three sun cascades run.
// Pack a real SpatialData so its old eight-byte field crossed a cache line.
#include <array>
#include <atomic>
#include <cassert>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <new>
#include <thread>

using u32 = std::uint32_t;
struct Fvector { float x, y, z; };
struct Fsphere { Fvector P; float R; };
class ISpatial_NODE;
class ISpatial_DB;
#define XR_PLATFORM_APPLE
#define ZoneScoped
#pragma pack(push, 4)
#include "sector.inl"
#pragma pack(pop)
constexpr u32 STYPE_RENDERABLE = 1;
constexpr u32 STYPEFLAG_INVALIDSECTOR = 1 << 16;

struct SpatialBase
{
    SpatialData& spatial;
    Fvector last_sector_point{};
    Fvector spatial_sector_point() { return spatial.sphere.P; }
    void spatial_updatesector_internal(IRender_Sector::sector_id_t);
};
#include "publish.inl"

static int visible(const SpatialData& data)
{
    constexpr std::array<int, 3> Sectors{21, 42, 63};
    do
    {
#include "sector-read.inl"
        assert(type & STYPE_RENDERABLE);
        return Sectors.at(sector_id);
    } while (false);
    return -1;
}

int main()
{
    alignas(128) unsigned char bytes[256]{};
    static_assert(offsetof(SpatialData, sector_id) == 44);
    static_assert(alignof(SpatialData) == 4);
    auto& data = *new (bytes + 80) SpatialData{};
    assert(reinterpret_cast<uintptr_t>(&data.sector_id) % 128 == 124);
    SpatialBase main{data};
    data.type = STYPE_RENDERABLE | STYPEFLAG_INVALIDSECTOR;
    assert(visible(data) == -1);
    main.spatial_updatesector_internal(2);
    assert(visible(data) == 63 && data.type == STYPE_RENDERABLE);
    data.type |= STYPEFLAG_INVALIDSECTOR;
    main.spatial_updatesector_internal(IRender_Sector::INVALID_SECTOR_ID);
    assert(visible(data) == 63 && data.type == STYPE_RENDERABLE);
    for (u32 invalid : {3u, 65535u, 0xffffffffu})
    {
        data.sector_id = invalid;
        assert(visible(data) == -1);
    }

    std::atomic<int> ready{0};
    std::atomic<bool> start{false};
    std::array<std::thread, 3> workers;
    for (auto& worker : workers)
        worker = std::thread([&] {
            ++ready;
            while (!start.load())
                std::this_thread::yield();
            for (int i = 0; i < 100000; ++i)
            {
                const int sector = visible(data);
                assert(sector == -1 || sector == 21 || sector == 42);
            }
        });
    while (ready.load() < 3)
        std::this_thread::yield();
    start = true;
    for (u32 i = 0; i < 100000; ++i)
    {
        data.type |= STYPEFLAG_INVALIDSECTOR;
        data.sector_id = IRender_Sector::INVALID_SECTOR_ID;
        main.spatial_updatesector_internal(i % 2);
    }
    for (auto& worker : workers)
        worker.join();
    assert(visible(data) == 42 && data.type == STYPE_RENDERABLE);
    data.~SpatialData();
    std::puts("Spatial sectors passed (packed cache boundary, invalid indices and concurrent sun cascades)");
}
