#include "stdafx.h"
#if defined(XR_PLATFORM_APPLE) && defined(USE_OGL)
#include "MetalDriver.h"
#endif
#include "r__sync_point.h"

#include "QueryHelper.h"

#if defined(XR_PLATFORM_APPLE) && defined(USE_OGL)
#include <chrono>
#include <thread>
#endif

namespace xray::render::RENDER_NAMESPACE
{
#ifdef USE_OGL
// Assert this just in case
static_assert(sizeof(void*) == sizeof(GLsync), "void* is used instead of GLsync, sizes should match");

#ifdef XR_PLATFORM_APPLE
void R_sync_point::Create()
{
    q_sync_count = 0;
}

void R_sync_point::Destroy()
{
    if (q_sync_point[0])
    {
        CHK_GL(glDeleteSync(static_cast<GLsync>(q_sync_point[0])));
        q_sync_point[0] = nullptr;
    }
}
#else
void R_sync_point::Create() {}
void R_sync_point::Destroy() {}
#endif

bool R_sync_point::Wait(u32 /*wait_sleep*/, u64 timeout)
{
    ZoneScoped;
#ifdef XR_PLATFORM_APPLE
    // The first frame has no predecessor. On subsequent frames wait only for
    // the previous boundary so the CPU can submit work while the GPU renders.
    if (!q_sync_point[0])
        return true;
    if (xrmetal::current())
    {
        // The native command-buffer callback wakes the render thread.
        // The engine timeout is in milliseconds and the fence takes nanoseconds.
        const auto result = glClientWaitSync(static_cast<GLsync>(q_sync_point[0]),
            GL_SYNC_FLUSH_COMMANDS_BIT, timeout * 1000000ull);
        return result == GL_ALREADY_SIGNALED || result == GL_CONDITION_SATISFIED;
    }
#else
    CHK_GL(q_sync_point[q_sync_count] = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0));
#endif

#ifdef XR_PLATFORM_WEB
    return true; // WebGL cannot block on a fence; End() still deletes it
#endif

#ifdef XR_PLATFORM_APPLE
    // Apple's GL driver can spin on a positive timeout for most of the frame.
    // Submit once. Only yield the core while the previous frame is outstanding.
    using namespace std::chrono;
    const auto deadline = steady_clock::now() + milliseconds(timeout);
    const auto fence = static_cast<GLsync>(q_sync_point[0]);
    auto status = glClientWaitSync(fence, GL_SYNC_FLUSH_COMMANDS_BIT, 0);
    while (status == GL_TIMEOUT_EXPIRED)
    {
        const auto remaining = deadline - steady_clock::now();
        if (remaining <= steady_clock::duration::zero())
            break;
        std::this_thread::sleep_for(std::min<steady_clock::duration>(microseconds(190), remaining));
        status = glClientWaitSync(fence, 0, 0);
    }
#else
    const auto status = glClientWaitSync((GLsync)q_sync_point[q_sync_count],
        GL_SYNC_FLUSH_COMMANDS_BIT, timeout * 1000 * 1000);
#endif

    bool result = false;
    switch (status)
    {
    case GL_ALREADY_SIGNALED:
    case GL_CONDITION_SATISFIED:
        result = true;
        break;

    case GL_TIMEOUT_EXPIRED:
        // This is bad, but we skip it.
        break;

    case GL_WAIT_FAILED:
        Log("! R_sync_point::Wait raised GL_WAIT_FAILED");
        [[fallthrough]];
    default:
        NODEFAULT;
    }
    return result;
}

void R_sync_point::End()
{
#ifdef XR_PLATFORM_APPLE
    Destroy();
    CHK_GL(q_sync_point[0] = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0));
#else
    q_sync_count = (q_sync_count + 1) % HW.Caps.iGPUNum;
    CHK_GL(glDeleteSync((GLsync)q_sync_point[q_sync_count]));
#endif
}
#elif defined(USE_DX11)
void R_sync_point::Create()
{
    for (u32 i = 0; i < HW.Caps.iGPUNum; ++i)
        R_CHK(CreateQuery((ID3DQuery**)&q_sync_point[i], D3D_QUERY_EVENT));
    // Prevent error on first get data
    CHK_DX(EndQuery((ID3DQuery*)q_sync_point[0]));
}

void R_sync_point::Destroy()
{
    for (u32 i = 0; i < HW.Caps.iGPUNum; ++i)
        R_CHK(ReleaseQuery((ID3DQuery*)q_sync_point[i]));
}

bool R_sync_point::Wait(u32 wait_sleep, u64 timeout)
{
    ZoneScoped;
    CTimer T;
    T.Start();
    BOOL result = FALSE;
    HRESULT hr = S_FALSE;
    while ((hr = GetData((ID3DQuery*)q_sync_point[q_sync_count], &result, sizeof(result))) == S_FALSE)
    {
        if (!SwitchToThread())
            Sleep(wait_sleep);
        if (T.GetElapsed_ms() > timeout)
        {
            result = FALSE;
            break;
        }
    }
    return result;
}

void R_sync_point::End()
{
    q_sync_count = (q_sync_count + 1) % HW.Caps.iGPUNum;
    CHK_DX(EndQuery((ID3DQuery*)q_sync_point[q_sync_count]));
}
#else
#   error No graphics API selected or enabled!
#endif
} // namespace xray::render::RENDER_NAMESPACE
