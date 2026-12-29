#pragma once
#include <cstdint>
#include <mach/mach_time.h>

extern int ps_fps_limit;
extern int ps_fps_limit_in_menu;

namespace MacFramePacer
{
inline bool presented = false;

inline void wait(int fps)
{
    static const auto ticksPerSecond = []
    {
        mach_timebase_info_data_t info{};
        mach_timebase_info(&info);
        return 1000000000ull * info.denom / info.numer;
    }();
    static uint64_t next = 0;
    static int previous = 0;
    if (fps <= 0 || fps >= 501)
    {
        next = 0;
        return;
    }
    const uint64_t period = ticksPerSecond / fps;
    const uint64_t now = mach_absolute_time();
    if (!next || fps != previous || now > next + period)
        next = now;
    previous = fps;
    if (now < next)
    {
        // Long sleeps on macOS can wake several milliseconds late. Approach
        // the same absolute deadline in shorter, blocking waits. No busy loop.
        const uint64_t coarse = ticksPerSecond * 2500 / 1000000;
        const uint64_t fine = ticksPerSecond * 600 / 1000000;
        if (now + coarse < next)
            mach_wait_until(next - coarse);
        if (mach_absolute_time() + fine < next)
            mach_wait_until(next - fine);
        if (mach_absolute_time() < next)
            mach_wait_until(next);
    }
    next += period;
    presented = true;
}
}
