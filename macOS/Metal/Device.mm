#include "Backend.h"
#include <cstdlib>
#include <pthread/qos.h>

namespace xrmetal
{
Driver* hw = nullptr;
static thread_local bool rendering = false;
static SDL_Window* window = nullptr;

// Only request QoS for foreground frame submission. Respect any explicit
// priority already in effect and avoid overriding a later external change.
void RenderPriority::update(bool active)
{
    if (focused == active) return;
    focused = active;
    qos_class_t prior = QOS_CLASS_UNSPECIFIED;
    int relative = 0;
    if (pthread_get_qos_class_np(pthread_self(), &prior, &relative) != 0) return;
    if (active)
        raised = prior == QOS_CLASS_DEFAULT && relative == 0 &&
            pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0) == 0;
    else if (raised)
    {
        if (prior == QOS_CLASS_USER_INITIATED && relative == 0)
            pthread_set_qos_class_self_np(QOS_CLASS_DEFAULT, 0);
        raised = false;
    }
}

void resignFocus()
{
    // The engine can stop presenting while inactive.
    if (hw && rendering) hw->priority.update(false);
}

[[noreturn]] void fail(const char* reason, const char* detail)
{
    std::fprintf(stderr, "! Metal: %s %s\n", reason, detail ? detail : "");
    std::fflush(stderr);
    std::_Exit(72);
}

bool requested()
{
    static const bool use = [] {
        const char* choice = std::getenv("OPENXRAY_METAL");
        return choice && !std::strcmp(choice, "1");
    }();
    return use;
}

bool supported()
{
    @autoreleasepool
    {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        return device && [device supportsFamily:MTLGPUFamilyApple7] && device.supportsBCTextureCompression;
    }
}

bool tessellation(bool gameSetting)
{
    const char* option = std::getenv("OPENXRAY_TESSELLATION");
    if (option && !std::strcmp(option, "0")) return false;
    if (option && !std::strcmp(option, "1")) return true;
    return gameSetting;
}

bool create(SDL_Window* target, bool hidden)
{
    @autoreleasepool
    {
        if (hw || (!target && !hidden) || !supported())
            return false;
        auto driver = std::make_unique<Driver>();
        auto& d = *driver;
        d.device = MTLCreateSystemDefaultDevice();
        d.queue = [d.device newCommandQueue];
        if (!d.queue)
            return false;
        d.queue.label = @"X-Ray";
        d.name = d.device.name.UTF8String;
        d.trace = std::getenv("OPENXRAY_METAL_TIMINGS") != nullptr;
        if (!hidden)
        {
            d.view = SDL_Metal_CreateView(target);
            if (!d.view)
                return false;
            d.layer = (__bridge CAMetalLayer*)SDL_Metal_GetLayer(d.view);
            d.layer.device = d.device;
            d.layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
            d.layer.framebufferOnly = YES;
            d.layer.presentsWithTransaction = NO;
            d.layer.maximumDrawableCount = 3;
            d.layer.allowsNextDrawableTimeout = YES;
        }
        d.initializeBuiltins();
        hw = driver.release();
        rendering = true;
        window = target;
        installCommands();
        std::fprintf(stderr, "* Metal device: %s, %s\n", hw->name.c_str(), hidden ? "offscreen" : "CAMetalLayer");
        return true;
    }
}

void destroy()
{
    if (!hw) return;
    resignFocus();
    @autoreleasepool
    {
        hw->submit(true);
        if (hw->trace)
            std::fprintf(stderr, "* Metal input triangles: head %llu PN %llu height %llu\n",
                hw->headTriangles, hw->pnTriangles, hw->heightTriangles);
        if (hw->view)
            SDL_Metal_DestroyView(hw->view);
        delete hw;
        hw = nullptr;
        rendering = false;
        window = nullptr;
    }
}

bool makeCurrent(bool enabled)
{
    if (!enabled) resignFocus();
    rendering = enabled && hw != nullptr;
    return !enabled || rendering;
}

bool current() { return rendering && hw; }

void vsync(bool enabled)
{
    if (hw && hw->layer) hw->layer.displaySyncEnabled = enabled;
}

void size(int& w, int& h)
{
    SDL_Metal_GetDrawableSize(window, &w, &h);
    w = std::max(w, 1);
    h = std::max(h, 1);
    CGSize size = CGSizeMake(w, h);
    if (!CGSizeEqualToSize(hw->layer.drawableSize, size))
        hw->layer.drawableSize = size;
}

void present()
{
    if (window && hw->view && rendering)
    {
        const auto flags = SDL_GetWindowFlags(window);
        hw->priority.update((flags & SDL_WINDOW_INPUT_FOCUS) && !(flags & (SDL_WINDOW_HIDDEN | SDL_WINDOW_MINIMIZED)));
    }
    @autoreleasepool { hw->finishFrame(); }
}

void Driver::begin()
{
    if (cmd) return;
    @autoreleasepool
    {
        if (complete->error.load(std::memory_order_acquire))
            fail("The previous command buffer failed");
        cmd = [queue commandBuffer];
        if (!cmd) fail("Command queue exhausted");
        visibility = [device newBufferWithLength:65536 options:shared];
        visOffset = 0;
    }
}

void Driver::end()
{
    if (!encoder) return;
    [encoder endEncoding];
    encoder = nil;
}

void Completion::signal(uint64_t serial)
{
    {
        // Use the same lock as the wait predicate so a callback between
        // checking the serial and sleeping cannot lose a wakeup.
        std::lock_guard lock(mutex);
        if (last.load(std::memory_order_relaxed) < serial)
            last.store(serial, std::memory_order_release);
    }
    changed.notify_all();
}

bool Completion::wait(uint64_t serial, uint64_t timeoutNs)
{
    const auto ready = [&] { return last.load(std::memory_order_acquire) >= serial; };
    if (!timeoutNs) return ready();
    std::unique_lock lock(mutex);
    using namespace std::chrono;
    const auto now = steady_clock::now();
    const auto limit = duration_cast<nanoseconds>(steady_clock::time_point::max() - now);
    if (timeoutNs >= uint64_t(limit.count()))
    {
        changed.wait(lock, ready);
        return true;
    }
    return changed.wait_until(lock, now + nanoseconds(timeoutNs), ready);
}

void Driver::submit(bool wait)
{
    @autoreleasepool
    {
        end();
        if (cmd)
        {
            auto done = complete;
            const uint64_t sequence = serial++, number = frame;
            const bool report = trace;
            const unsigned calls = draws, count = passes;
            [cmd addCompletedHandler:^(id<MTLCommandBuffer> buffer) {
                if (buffer.status == MTLCommandBufferStatusError)
                {
                    std::fprintf(stderr, "! Metal GPU failure: %s\n", buffer.error.description.UTF8String);
                    done->error.store(true, std::memory_order_release);
                }
                if (report)
                    std::fprintf(stderr, "* Metal timer frame %llu serial %llu draws %u passes %u gpu %.4f ms\n",
                        number, sequence, calls, count, (buffer.GPUEndTime - buffer.GPUStartTime) * 1000.0);
                done->signal(sequence);
            }];
            if (drawable)
            {
                [cmd presentDrawable:drawable];
                drawable = nil;
            }
            [cmd commit];
            submitted = cmd;
            cmd = nil;
            visibility = nil;
        }
        if (wait && submitted)
        {
            [submitted waitUntilCompleted];
            if (submitted.status == MTLCommandBufferStatusError) fail("Submission failed");
        }
    }
}

void Driver::finishFrame()
{
    submit(false);
    uploads[frame % uploads.size()].last = submitted;
    ++frame;
    auto& next = uploads[frame % uploads.size()];
    if (next.last && next.last.status < MTLCommandBufferStatusCompleted)
        [next.last waitUntilCompleted];
    next.page = next.position = 0;
    next.last = nil;
    passes = draws = 0;
}

void Driver::beginQuery(GLuint index)
{
    if (visOffset >= 65536) submit(false);
    begin();
    activeQuery = index;
    auto& q = queries[index];
    q.serial = serial;
    q.results = visibility;
    q.offset = visOffset;
    visOffset += sizeof(uint64_t);
    if (encoder)
        [encoder setVisibilityResultMode:MTLVisibilityResultModeCounting offset:q.offset];
}

void Driver::endQuery()
{
    if (encoder)
        [encoder setVisibilityResultMode:MTLVisibilityResultModeDisabled offset:0];
    activeQuery = 0;
}

uint64_t Driver::query(GLuint index, GLenum pname)
{
    auto& q = queries[index];
    bool ready = q.serial <= complete->last.load(std::memory_order_acquire);
    if (pname == GL_QUERY_RESULT_AVAILABLE)
        return ready;
    if (!ready)
        submit(true);
    return q.results ? static_cast<const uint64_t*>(q.results.contents)[q.offset / 8] : 0;
}
} // namespace xrmetal
