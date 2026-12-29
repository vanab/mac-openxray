// Stand-ins for the engine allocator, GL driver and the math types used by the
// unmodified functions extracted from the patched checkout by RenderTests.py.
#include <algorithm>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <iterator>
#include <memory>
#include <random>
#include <thread>
#include <type_traits>
#include <vector>

using u8 = uint8_t;
using u32 = uint32_t;
using u64 = uint64_t;
using GLuint = u32;
#define XR_PLATFORM_APPLE
#define USE_OGL
#define ZoneScoped
#define __fastcall
#define VERIFY assert
#define R_ASSERT assert
#define ZeroMemory(p, n) std::memset(p, 0, n)
#define CopyMemory std::memcpy
template<class T, class A = std::allocator<T>> using xr_vector = std::vector<T, A>;
template<class T> struct xr_allocator {
    using value_type = T;
    static T* allocate(size_t n) { return std::allocator<T>{}.allocate(n); }
    static void deallocate(T* p, size_t n) { std::allocator<T>{}.deallocate(p, n); }
    static void construct(T* p) { new (p) T(); }
};

struct CHWCaps { static constexpr u32 MAX_GPUS = 2; };
struct R_constant_load { GLuint program, location; bool macSingle; };
struct Fvector
{
    float x, y, z;
    void set(float a, float b, float c) { x = a; y = b; z = c; }
    float dotproduct(const Fvector& v) const { return x * v.x + y * v.y + z * v.z; }
};
struct Fmatrix { Fvector i, j, k, c; float pad[4]; };
struct Plane {
    Fvector n;
    float d;
    float classify(const Fvector& p) const { return n.dotproduct(p) + d; }
};
struct CFrustum { Plane planes[5]; size_t p_count; };

#define CHK_GL(expr) do { expr; } while (false)
#define NODEFAULT assert(false)
#define Log(msg) assert(false)
enum { GL_ALREADY_SIGNALED, GL_CONDITION_SATISFIED, GL_TIMEOUT_EXPIRED, GL_WAIT_FAILED,
       GL_SYNC_GPU_COMMANDS_COMPLETE, GL_SYNC_FLUSH_COMMANDS_BIT };
using GLsync = int*;
namespace xrmetal
{
bool enabled = false;
bool current() { return enabled; }
}
u64 expectedWaitNs = 0;
int fences = 0, waits = 0, live = 0, result = GL_ALREADY_SIGNALED;
int retries = 0, probes = 0;
GLsync glFenceSync(int mode, int flags)
{
    assert(mode == GL_SYNC_GPU_COMMANDS_COMPLETE && !flags && !live);
    ++live;
    return new int(++fences);
}
int glClientWaitSync(GLsync s, int flags, u64 timeout)
{
    assert(s && *s == fences && timeout == expectedWaitNs);
    assert(flags == (probes == 0 ? GL_SYNC_FLUSH_COMMANDS_BIT : 0));
    ++waits;
    return ++probes <= retries ? GL_TIMEOUT_EXPIRED : result;
}
void glDeleteSync(GLsync s)
{
    assert(live == 1 && s && *s == fences);
    --live;
    delete s;
}

struct Lock {};
struct ScopeLock { explicit ScopeLock(Lock*) {} };
struct CTimer { void Start() {} };
struct { const char* Params = ""; } Core;
struct { u32 dwFrame = 0; } Device;
struct {
    struct {
        u32 OcclusionQueries = 0, OcclusionCulled = 0;
        struct { void Begin() {} void End() {} } Wait;
    } BasicStats;
} RImplementation;
using HRESULT = int;
enum { R__NUM_PARALLEL_CONTEXTS = 4, D3D_QUERY_OCCLUSION, GL_QUERY_RESULT_AVAILABLE,
       GL_TRUE = 1, S_FALSE = 1 };
#define FAILED(hr) ((hr) < 0)
#define CHK_DX(expr) assert((expr) == 0)
#define Msg(...) assert(false)
GLuint queries = 0, polls = 0, reads = 0, ready = 0, samples = 0;
int CreateQuery(GLuint* query, int) { *query = ++queries; return 0; }
int BeginQuery(GLuint q) { assert(q && q <= queries); return 0; }
int EndQuery(GLuint q) { assert(q && q <= queries); return 0; }
void ReleaseQuery(GLuint q) { if (q) --queries; }
void glGetQueryObjectuiv(GLuint q, u32 mode, GLuint* value)
{
    assert(q && q <= queries && mode == GL_QUERY_RESULT_AVAILABLE);
    ++polls;
    *value = ready;
}
int GetData(GLuint q, u32* value, size_t size)
{
    assert(q && q <= queries && size == sizeof(*value));
    ++reads;
    *value = samples;
    return 0;
}

#include "renderer.inl"

struct Items : std::vector<int>
{
    static inline int count = 0;
    Items() { ++count; }
    ~Items() { --count; }
};

static void checkPreset(const char* args, bool saved, bool presetDefault, int expectedLimit)
{
    struct { const char* Params; } Core{args};
    struct Commands
    {
        bool enabled, presetDefault;
        int presets = 0, limit = 0;
        bool GetBool(const char* name) const
        {
            assert(!std::strcmp(name, "r2_dof_enable"));
            return enabled;
        }
        void Execute(const char* command)
        {
            if (!std::strcmp(command, "_preset Extreme"))
            {
                ++presets;
                enabled = presetDefault;
            }
            else if (!std::strcmp(command, "r2_dof_enable on")) enabled = true;
            else if (!std::strcmp(command, "r2_dof_enable off")) enabled = false;
            else if (!std::strcmp(command, "rs_fps_limit 60")) limit = 60;
            else if (!std::strcmp(command, "rs_fps_limit 501")) limit = 501;
        }
    } commands{saved, presetDefault};
    auto* Console = &commands;
#include "preset.inl"
    assert(commands.enabled == saved);
    assert(commands.limit == expectedLimit);
    assert(commands.presets == (expectedLimit != 0));
}

int main()
{
    for (const bool saved : {false, true})
        for (const bool presetDefault : {false, true})
        {
            checkPreset("-cs ", saved, presetDefault, 0);
            checkPreset("-cs -mac_extreme ", saved, presetDefault, 60);
            checkPreset("-cs -mac_extreme -mac_uncapped ", saved, presetDefault, 501);
        }
    std::puts("Depth of field preserved for both maximum presets and custom settings");
    using namespace xray::render::RENDER_NAMESPACE;
    R_sync_point sync;
    for (int reset = 0; reset < 4; ++reset)
    {
        sync.Create();
        const int before = waits;
        assert(sync.Wait(0, 5) && waits == before && !live);
        for (int status : {GL_ALREADY_SIGNALED, GL_CONDITION_SATISFIED, GL_TIMEOUT_EXPIRED})
        {
            sync.End();
            result = status;
            probes = 0;
            assert(sync.Wait(0, 0) == (status != GL_TIMEOUT_EXPIRED));
            assert(probes == 1);
        }
        assert(waits == before + 3);
        probes = 0;
        retries = 2;
        result = GL_CONDITION_SATISFIED;
        assert(sync.Wait(0, 500) && probes == 3);
        probes = retries = 0;
        result = GL_TIMEOUT_EXPIRED;
        assert(!sync.Wait(0, 2) && probes >= 1);
        xrmetal::enabled = true;
        expectedWaitNs = 500000000;
        probes = 0;
        assert(!sync.Wait(0, 500) && probes == 1);
        probes = 0;
        result = GL_CONDITION_SATISFIED;
        assert(sync.Wait(0, 500) && probes == 1);
        xrmetal::enabled = false;
        expectedWaitNs = 0;
        sync.Destroy();
        sync.Destroy();
        assert(!live);
    }

    {
        R_occlusion occlusion;
        occlusion.occq_create(2);
        auto issue = [&occlusion] {
            u32 id = ~0u;
            occlusion.occq_begin(id);
            occlusion.occq_end(id);
            return id;
        };
        for (u32 i = 0; i < 2048; ++i)
        {
            u32 first = issue(), second = issue();
            assert(first != second);
            ready = 0;
            assert(occlusion.occq_get(second, false) == ~0u && reads == i);
            ready = 1;
            samples = i;
            assert(occlusion.occq_get(first, false) == i && reads == i + 1);
            assert(queries == 2);
        }
        assert(RImplementation.BasicStats.OcclusionCulled == 1);
        u32 exact = issue();
        ready = 0;
        samples = 139;
        assert(occlusion.occq_get(exact) == samples && polls == 4096 && reads == 2049);
        for (u32 i = 0; i < 2048; ++i)
        {
            u32 valid = issue(), invalidated = issue();
            occlusion.occq_discard(invalidated);
            assert(invalidated == ~0u);
            invalidated = issue();
            assert(invalidated != valid && queries == 2);
            occlusion.occq_discard(invalidated);
            occlusion.occq_discard(valid);
        }
        assert(reads == 2049 && polls == 4096);
        u32 old = issue();
        occlusion.occq_destroy();
        occlusion.occq_discard(old);
        assert(old == ~0u);
    }
    assert(queries == 0);

    MacUniformCache uniforms;
    R_constant_load a{12, 31, true}, b{12 + 4096, 31, true}, array{17, 7, false};
    assert(uniforms.changed(a, 2.f) && !uniforms.changed(a, 2.f));
    assert(uniforms.changed(b, 2.f) && uniforms.changed(a, 3.f));
    assert(uniforms.changed(a, 0.f) && uniforms.changed(a, -0.f));
    assert(uniforms.changed(array, 19) && uniforms.changed(array, 19));
    Fmatrix m{};
    assert(uniforms.changed(a, m) && !uniforms.changed(a, m));
    m.c.y = 1;
    assert(uniforms.changed(a, m));
    uniforms.reset();
    assert(uniforms.changed(a, m));

    xr_fixed_map<int, Items> map;
    for (int i = 0; i < 275; ++i)
        map[i].push_back(i);
    assert(map.allocated() == 512 && Items::count == 512);
    for (int i = 0; i < 275; ++i)
    {
        assert(map[i].size() == 1 && map[i].front() == i);
        map[i].clear();
    }
    map.clear();
    reset(map, true);
    assert(map.allocated() == 512 && map[10].empty());
    map[10].push_back(12);
    reset(map, true);
    assert(map.empty() && Items::count == 0);
    map[1].clear();
    map.clear();
    reset(map, false);
    assert(Items::count == 0);

    // Check face rejection against every vertex of the real light mesh,
    // transformed to world space independently of the plane-space test.
    std::mt19937 rng(44);
    std::uniform_real_distribution<float> random(-1, 1);
    int rejected = 0;
    for (int t = 0; t < 10000; ++t)
    {
        auto vec = [&] { return Fvector{random(rng), random(rng), random(rng)}; };
        Fmatrix f{vec(), vec(), vec(), vec(), {}};
        CFrustum view{};
        view.p_count = 5;
        bool outside = false;
        for (auto& plane : view.planes)
        {
            plane = {vec(), random(rng) - 0.4f};
            bool all = true;
            for (auto v : du_sphere_part_vertices)
            {
                Fvector p{f.c.x + f.i.x*v.x + f.j.x*v.y + f.k.x*v.z,
                          f.c.y + f.i.y*v.x + f.j.y*v.y + f.k.y*v.z,
                          f.c.z + f.i.z*v.x + f.j.z*v.y + f.k.z*v.z};
                if (plane.classify(p) <= 0.f)
                    all = false;
            }
            outside |= all;
        }
        if (macFaceOutsideView(view, f))
        {
            assert(outside);
            ++rejected;
        }
    }
    assert(rejected > 100 && rejected < 9900);
    std::puts("Renderer checks passed (fences, visibility queries, uniforms, pass storage, 10000 light volumes)");
}
