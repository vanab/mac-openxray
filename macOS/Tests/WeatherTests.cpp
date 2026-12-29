// Exercise the real flight parser and weather selection without game assets.
#include <algorithm>
#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>

struct Rail
{
#include "weather-fields.inl"
};

struct Frame
{
    float exec_time_loaded;
};

struct Weather
{
    std::map<std::string, std::vector<const Frame*>> WeatherFXs;
    std::map<std::string, int> WeatherCycles;
    std::string CurrentWeatherName;
    std::vector<int> times;
    bool effect{};

    void SetGameTime(float t, float speed)
    {
        assert(t >= 0 && t < 86400 && speed == 1.f);
        times.push_back(int(t));
    }

    void SetWeather(const char* name, bool forced)
    {
        assert(forced);
        if (WeatherCycles.count(name))
            CurrentWeatherName = name;
        effect = false;
    }

    bool SetWeatherFX(const char* name)
    {
        assert(!effect && WeatherFXs.count(name));
        CurrentWeatherName = name;
        effect = true;
        return true;
    }
};

[[noreturn]] static void fail(const char* message) { throw std::string(message); }

static void apply(Weather& env, const char* text)
{
    Rail r;
    auto* file = std::tmpfile();
    assert(file);
    std::fprintf(file, "%s 2 1 0", text);
    std::rewind(file);
    const bool tour = false;
    try
    {
#include "weather-parse.inl"
    }
    catch (...)
    {
        std::fclose(file);
        throw;
    }
    std::fclose(file);
#include "weather-apply.inl"
    env.SetGameTime(float(r.time), 1.f);
}

int main()
{
    Weather env;
    Frame start{0}, first{10}, last{1400}, sentinel{86400};
    env.WeatherFXs["full_fx_surge_day"] = {&start, &first, &last, &sentinel};
    env.WeatherFXs["p_surge_day"] = {&sentinel, &first, &start};
    env.WeatherCycles["default_clear"] = 1;
    env.WeatherCycles["[default]"] = 1;
    env.WeatherCycles["default"] = 1;

    apply(env, "full_fx_surge_day 54000");
    assert(env.CurrentWeatherName == "full_fx_surge_day" && env.effect);
    assert(env.times == std::vector<int>({52795, 54000}));
    env.times.clear();
    apply(env, "full_fx_surge_day@1400 1405");
    assert(env.effect && env.times == std::vector<int>({0, 1405}));
    apply(env, "cycle_default 0");
    assert(!env.effect && env.CurrentWeatherName == "[default]");
    env.WeatherCycles.erase("default_clear");
    apply(env, "p_surge_day@10 600");
    assert(env.effect && env.times.back() == 600 && env.times[env.times.size() - 2] == 585);
    apply(env, "default 86399");
    assert(!env.effect && env.CurrentWeatherName == "default");
    for (const char* text : {"@0 15", "rain@ 60", "rain@2@3 25", "rain@x 3600", "unknown 10",
            "p_surge_day@10 14", "p_surge_day@11 200", "p_surge_day@86400 10", "unknown@0 8",
            "default 86400", "p_surge_day@92233720368547758070 100"})
    {
        try
        {
            apply(env, text);
            assert(false && "Accepted invalid weather request");
        }
        catch (const std::string&) {}
    }
    std::puts("Weather cycles, effect offsets and legacy emission timings passed.");
}
