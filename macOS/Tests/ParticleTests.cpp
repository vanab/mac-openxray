// Exercise the engine's actual enqueue, drain and emitter update methods.
#include <atomic>
#include <cassert>
#include <cstdio>
#include <mutex>
#include <thread>
#include <vector>

#define XR_PLATFORM_APPLE
#define USE_OGL
#define VERIFY assert
using u32 = unsigned;
using BOOL = int;
using Lock = std::mutex;
struct ScopeLock
{
    static inline thread_local int depth = 0;
    std::lock_guard<Lock> guard;
    explicit ScopeLock(Lock* lock) : guard(*lock) { ++depth; }
    ~ScopeLock() { --depth; }
};
bool g_bRendering = true;
struct dxRender_Visual { unsigned deletions = 0; };
struct CModelPool
{
    std::vector<dxRender_Visual*> ModelsToDelete;
    void Delete(dxRender_Visual*&, BOOL);
    void DeleteQueue();
    void DeleteInternal(dxRender_Visual*& model, BOOL = false)
    {
        assert(!g_bRendering && !ScopeLock::depth);
        assert(model && !model->deletions);
        ++model->deletions;
        model = nullptr;
    }
};

constexpr int rsDrawParticles = 1;
struct { bool enabled = true; bool test(int) const { return enabled; } } psDeviceFlags;
struct { u32 dwTimeGlobal = 123; } Device;
struct IRenderable {};
struct IParticleCustom
{
    unsigned ticks = 0;
    unsigned elapsed = 0;
    void OnFrame(u32 dt)
    {
        ++ticks;
        std::this_thread::yield();
        elapsed += dt;
    }
};
template<class T> T smart_cast(IParticleCustom* p) { return p; }
struct Renderer
{
    std::atomic<unsigned> views{0};
    void add_Visual(u32, IRenderable*, IParticleCustom*, int) { ++views; }
} renderer;
struct { Renderer* Render = &renderer; } GEnv;
struct CParticlesObject
{
    Lock render_lock;
    u32 dwLastTime = 100;
    struct { IParticleCustom* visual = nullptr; int xform = 0; } renderable;
    void renderable_Render(u32, IRenderable*);
};

#include "particles.inl"

int main()
{
    constexpr unsigned workers = 8, count = 4096;
    std::vector<dxRender_Visual> models(workers * count);
    CModelPool pool;
    IParticleCustom effect;
    CParticlesObject object;
    object.renderable.visual = &effect;
    std::atomic<unsigned> ready{0};
    std::vector<std::thread> threads;
    for (unsigned i = 0; i < workers; ++i)
        threads.emplace_back([&, i] {
            ++ready;
            while (ready.load() < workers)
                std::this_thread::yield();
            object.renderable_Render(i, nullptr);
            for (unsigned j = 0; j < count; ++j)
            {
                auto* model = &models[i * count + j];
                pool.Delete(model, false);
                assert(!model);
            }
        });
    for (auto& thread : threads)
        thread.join();
    assert(effect.ticks == 1 && effect.elapsed == 23 && renderer.views == workers);
    Device.dwTimeGlobal += 16;
    object.renderable_Render(0, nullptr);
    assert(effect.ticks == 2 && effect.elapsed == 39 && renderer.views == workers + 1);
    assert(pool.ModelsToDelete.size() == models.size());
    g_bRendering = false;
    pool.DeleteQueue();
    pool.DeleteQueue();
    for (auto& model : models)
        assert(model.deletions == 1);
    dxRender_Visual immediate;
    auto* model = &immediate;
    pool.Delete(model, false);
    assert(immediate.deletions == 1 && !model && pool.ModelsToDelete.empty());
    std::puts("Particle rendering and deferred deletion passed");
}
