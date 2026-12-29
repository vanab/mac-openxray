#pragma once

#include <SDL.h>
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

// Only an explicit benchmark measures frames or stops the game. The launcher
// supplies a private working directory containing a copy of the selected save.
struct MacBenchmark
{
    static inline bool enabled = false;
    static inline bool hidden = false;
    static inline bool visiblePanorama = false;
    static inline bool sun = false;
    static inline bool flight = false;
    static inline int preview = -1;
    static inline unsigned draws{}, solid{}, trees{}, sector{};
    static inline bool flash{}, wet{}, rays{};
    static inline bool capture = false;
    static constexpr float warmupSeconds = 3.f;
    static inline int seconds = 24;

    static double clockMS()
    {
        static const double scale = 1000.0 / SDL_GetPerformanceFrequency();
        return SDL_GetPerformanceCounter() * scale;
    }

    static void configure(pcstr args)
    {
        // Keep hidden set during shutdown, even after recording has stopped.
        hidden = std::strstr(args, "-mac_bench") != nullptr;
        visiblePanorama = !hidden && std::strstr(args, "-mac_showbench ") != nullptr;
        enabled = hidden || visiblePanorama;
        if (!enabled)
            return;
        flight = std::strstr(args, "-mac_flight ") != nullptr;
        sun = std::strstr(args, "-mac_bench_sun") != nullptr;
        capture = std::getenv("OPENXRAY_BENCH_CAPTURE") != nullptr;
        if (const char* length = std::getenv("OPENXRAY_BENCH_SECONDS"))
            seconds = std::clamp(std::atoi(length), 5, 300);
        if (!hidden)
            return;

        // Without the Cocoa background hint SDL may activate an application
        // even when its only window was created with SDL_WINDOW_HIDDEN.
        SDL_SetHintWithPriority(SDL_HINT_MAC_BACKGROUND_APP, "1", SDL_HINT_OVERRIDE);
        SDL_SetHintWithPriority(SDL_HINT_VIDEO_ALLOW_SCREENSAVER, "1", SDL_HINT_OVERRIDE);
    }

    static bool passiveInput() { return hidden || flight || visiblePanorama; }

    static void verifyWindow(SDL_Window* window)
    {
        const Uint32 flags = SDL_GetWindowFlags(window);
        if (!(flags & SDL_WINDOW_HIDDEN) || (flags & (SDL_WINDOW_INPUT_FOCUS | SDL_WINDOW_SHOWN)) ||
            SDL_GetWindowGrab(window) || SDL_GetRelativeMouseMode())
        {
            // An offscreen run has no reason to acquire the display or input.
            // Exit without showing an error dialog or entering the game menu.
            std::fputs("Offscreen window invariant failed\n", stderr);
            std::fflush(stderr);
            std::_Exit(70);
        }
    }

    static bool record(double start, double draw, double finish)
    {
        struct Frame { double total, update, render; };
        static std::vector<Frame> samples;
        static double last = finish;
        static const double warmup = finish + warmupSeconds * 1000.0;
        if (samples.capacity() == 0)
            samples.reserve(seconds * 180);
        if (last >= warmup)
            samples.push_back({ finish - last, draw - start, finish - draw });
        last = finish;
        if (finish < warmup + seconds * 1000.0)
            return false;
        if (auto* f = std::fopen("frames.csv", "w"))
        {
            std::fprintf(f, "frame,update,render\n");
            for (const auto& s : samples)
                std::fprintf(f, "%.5f,%.5f,%.5f\n", s.total, s.update, s.render);
            std::fclose(f);
        }
        enabled = false;
        return true;
    }
};
