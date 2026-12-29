#pragma once
// Only a requested benchmark or a dedicated presentation reads this plan.
// A short shot uses a Bezier rail. Longer tours use equally timed poses.
#include <cmath>
#include <chrono>

namespace MacFlight
{
struct Pose
{
    Fvector eye{}, aim{};
};
struct Rail
{
    char weather[48]{};
    int time{}, effect = -1;
    float duration{}, warmup{};
    int preview{};
    Fvector from{}, control{}, to{}, aim0{}, aim1{};
    std::vector<Pose> path;
};
struct Frame
{
    double clock, interval, update, render;
    float fraction;
    unsigned triangles, draws, solid, trees, sector;
    float shafts, rain, farPlane, fog;
    bool flash, wet, rays, wfx;
    Fvector position;
};

class Session
{
    std::vector<Rail> rails;
    std::vector<Frame> frames;
    std::FILE* output = nullptr;
    size_t index = 0;
    double origin{}, start{}, previous{}, snapshot{};
    float fraction{};
    bool settling = true;
    bool applyWeather = true;
    bool measuring = false;

    [[noreturn]] static void fail(const char* message)
    {
        std::fprintf(stderr, "Flight aborted: %s\n", message);
        std::fflush(stderr);
        std::_Exit(71);
    }

    void readPlan()
    {
        auto* file = std::fopen("flight.txt", "r");
        char format[16]{}, level[64]{};
        unsigned count{};
        if (!file || std::fscanf(file, "%15[A-Z0-9] %63[a-z0-9_] %u", format, level, &count) != 3 ||
            (std::strcmp(format, "XRFLIGHT1") && std::strcmp(format, "XRFLIGHT2")) ||
            count == 0 || count > 256 || std::strcmp(level, g_pGameLevel->name().c_str()) != 0)
            fail("missing plan, wrong level or invalid number of shots");
        const bool tour = std::strcmp(format, "XRFLIGHT2") == 0;
        size_t remaining = 160000;
        rails.resize(count);
        for (auto& r : rails)
        {
            if (std::fscanf(file, " %47[a-z0-9_@] %d %f %f %d", r.weather, &r.time, &r.duration, &r.warmup, &r.preview) != 5 ||
                r.time < 0 || r.time >= 86400 || !(r.duration >= .5f && r.duration <= (tour ? 300.f : 120.f)) ||
                !(r.warmup >= .25f && r.warmup <= 30.f) || r.preview < 0 || r.preview > 1)
                fail("invalid weather, time or duration");
            // effect@seconds addresses the time within the effect. The
            // existing full-emission flight still samples the red sky.
            if (char* offset = std::strchr(r.weather, '@'))
            {
                *offset++ = 0;
                char* end{};
                const long value = std::strtol(offset, &end, 10);
                if (!*r.weather || end == offset || *end || value < 0 || value >= 86400)
                    fail("invalid effect offset");
                r.effect = int(value);
            }
            else if (!std::strcmp(r.weather, "full_fx_surge_day"))
                r.effect = 1200;
            const auto readVector = [file](Fvector* v)
            {
                if (std::fscanf(file, "%f %f %f", &v->x, &v->y, &v->z) != 3 ||
                    !(v->magnitude() < 10000.f))
                    fail("invalid camera position");
            };
            if (tour)
            {
                unsigned length{};
                if (std::fscanf(file, "%u", &length) != 1 || length < 2 || length > 16384 || length > remaining)
                    fail("invalid tour length");
                remaining -= length;
                r.path.resize(length);
                for (auto& pose : r.path)
                {
                    readVector(&pose.eye);
                    readVector(&pose.aim);
                }
            }
            else
                for (Fvector* v : { &r.from, &r.control, &r.to, &r.aim0, &r.aim1 })
                    readVector(v);
        }
        std::fclose(file);
        output = std::fopen("flight.csv", "wx");
        if (!output) fail("cannot create a new flight.csv");
        std::fputs("shot,clock_ms,frame,update,render,progress,polys,draws,static_verts,tree_verts,sector,shafts,rain,far,fog,lightning,wet,rays,wfx,x,y,z\n", output);
        Msg("* Mac flight loaded %s, %u shots", level, count);
    }

    void save()
    {
        if (frames.empty()) fail("no samples");
        for (const Frame& f : frames)
        {
            std::fprintf(output, "%zu,%.4f,%.5f,%.5f,%.5f,%.6f,%u,%u,%u,%u,%u,%.4f,%.3f,%.2f,%.2f,%d,%d,%d,%d,%.3f,%.3f,%.3f\n",
                index, f.clock, f.interval, f.update, f.render, f.fraction, f.triangles,
                f.draws, f.solid, f.trees, f.sector, f.shafts, f.rain, f.farPlane, f.fog, f.flash, f.wet,
                f.rays, f.wfx, f.position.x, f.position.y, f.position.z);
        }
        if (std::fflush(output) || std::ferror(output)) fail("flight.csv write failed");
        Msg("* Mac flight %zu/%zu %s time %d, %zu frames, %.2f FPS",
            index + 1, rails.size(), rails[index].weather, rails[index].time, frames.size(),
            1000. * frames.size() / (frames.back().clock - frames.front().clock + frames.front().interval));
        frames.clear();
    }

public:
    void prepare(CRenderDevice& d, double now)
    {
        if (rails.empty())
        {
            readPlan();
            origin = now;
            const double epoch = std::chrono::duration<double, std::milli>(
                std::chrono::system_clock::now().time_since_epoch()).count();
            Msg("* Flight origin %.3f", epoch - (MacBenchmark::clockMS() - now));
        }
        auto& env = g_pGamePersistent->Environment();
        auto& r = rails[index];
        const bool ready = d.b_is_Active && !d.dwPrecacheFrame && !load_screen_renderer.IsActive();
        if (applyWeather)
        {
            CCameraManager::ResetPP();
            const char* name = !std::strcmp(r.weather, "cycle_default") ? "[default]" : r.weather;
            if (r.effect >= 0)
            {
                const auto it = env.WeatherFXs.find(name);
                const int lead = r.effect + 5; // WFX_TRANS_TIME at 1x
                if (it == env.WeatherFXs.end() || r.time < lead)
                    fail("weather effect unavailable");
                int duration = 0;
                for (const auto* frame : it->second)
                    if (frame && frame->exec_time_loaded < 86400.f)
                        duration = std::max(duration, int(frame->exec_time_loaded));
                if (r.effect > duration)
                    fail("effect offset exceeds duration");
                const char* sky = env.WeatherCycles.find("default_clear") != env.WeatherCycles.end() ?
                    "default_clear" : "default";
                if (env.WeatherCycles.find(sky) == env.WeatherCycles.end())
                    fail("missing base weather");
                env.SetGameTime(float(r.time - lead), 1.f);
                env.SetWeather(sky, true);
                if (!env.SetWeatherFX(name)) fail("cannot start weather effect");
            }
            else
            {
                env.SetGameTime(float(r.time), 1.f);
                env.SetWeather(name, true);
            }
            if (!env.CurrentWeatherName.size() || std::strcmp(env.CurrentWeatherName.c_str(), name))
                fail("weather unavailable");
            applyWeather = false;
            frames.reserve(size_t(r.duration * 180.f));
        }
        env.SetGameTime(float(r.time), 1.f);
        if (ready && !start)
            start = now + r.warmup * 1000.;
        MacBenchmark::preview = -1;
        MacBenchmark::flash = false;
        MacBenchmark::wet = false;
        MacBenchmark::rays = false;
        if (snapshot > 0.)
        {
            fraction = .5f;
            if (now >= snapshot) MacBenchmark::preview = int(index);
        }
        else
        {
            fraction = !ready ? 0.f : std::clamp(float((now - start) / (1000. * r.duration)), 0.f, 1.f);
            if (ready && settling && now >= start)
            {
                start = now;
                fraction = 0.f;
                settling = false;
            }
            measuring = ready && !settling;
        }
        const float t = fraction;
        Fvector aim;
        auto& pos = d.vCameraPosition;
        if (r.path.empty())
        {
            aim.lerp(r.aim0, r.aim1, t);
            pos.mul(r.from, (1.f-t)*(1.f-t));
            pos.mad(r.control, 2.f*t*(1.f-t));
            pos.mad(r.to, t*t);
        }
        else
        {
            const float cursor = t * float(r.path.size() - 1);
            const size_t i = std::min(size_t(cursor), r.path.size() - 2);
            const float a = cursor - float(i);
            pos.lerp(r.path[i].eye, r.path[i+1].eye, a);
            aim.lerp(r.path[i].aim, r.path[i+1].aim, a);
        }
        auto& dir = d.vCameraDirection;
        dir.sub(aim, pos);
        if (!(dir.x * dir.x + dir.z * dir.z > .0001f)) fail("vertical or zero camera direction");
        dir.normalize();
        d.vCameraRight.set(dir.z, 0.f, -dir.x).normalize();
        d.vCameraTop.crossproduct(dir, d.vCameraRight);
        d.mView.build_camera_dir(pos, dir, d.vCameraTop);
        d.fFOV = 67.5f;
        d.fASPECT = float(d.dwHeight) / d.dwWidth;
        d.mProject.build_projection(deg2rad(d.fFOV), d.fASPECT, VIEWPORT_NEAR, std::max(env.CurrentEnv.far_plane, 10.f));
    }

    bool finish(double begin, double draw, double end)
    {
        if (rails.empty() || !start) return false;
        const Rail& r = rails[index];
        if (measuring)
        {
            const auto& sky = g_pGamePersistent->Environment().CurrentEnv;
            frames.push_back({ end - origin, end - previous, draw - begin, end - draw, fraction,
                GEnv.Render->GetCacheStatPolys(), MacBenchmark::draws, MacBenchmark::solid,
                MacBenchmark::trees, MacBenchmark::sector, sky.m_fSunShaftsIntensity,
                sky.rain_density, sky.far_plane, sky.fog_distance, MacBenchmark::flash, MacBenchmark::wet,
                MacBenchmark::rays, g_pGamePersistent->Environment().IsWFXPlaying(), Device.vCameraPosition });
        }
        previous = end;
        if (measuring && end - start >= 1000. * r.duration)
        {
            measuring = false;
            save();
            if (r.preview)
            {
                // The independent preview pose and GPU readback are outside
                // the measured interval, before the next shot's warmup.
                snapshot = MacBenchmark::clockMS() + 250.;
                return false;
            }
        }
        else if (MacBenchmark::preview < 0)
            return false;
        MacBenchmark::preview = -1;
        if (++index == rails.size())
        {
            std::fclose(output);
            output = nullptr;
            MacBenchmark::enabled = false;
            return true;
        }
        start = snapshot = 0.;
        settling = true;
        applyWeather = true;
        return false;
    }
};

inline Session& session()
{
    static Session instance;
    return instance;
}
}
