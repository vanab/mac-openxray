#pragma once
#include "CSLogic.h"
#include <string>
#include <string_view>

// The database belongs to the player. Specialize only the known 1.5.10
// scripts in memory. Retain the original Lua assignment and sort as fallbacks.
namespace CSScripts
{
struct Module
{
    unsigned size;
    unsigned checksum;
};

constexpr Module board{36837, 0x58972c86};
constexpr Module faction{31432, 0xb743fcac};
constexpr Module utils{20444, 0x4ae58949};

inline bool matches(const void* data, size_t length, Module expected)
{
    return length == expected.size && crc32(data, expected.size) == expected.checksum;
}

inline bool stock(const char* file, Module module)
{
    IReader* reader = FS.r_open("$game_scripts$", file);
    if (!reader)
        return false;
    const bool ok = matches(reader->pointer(), reader->length(), module);
    FS.r_close(reader);
    return ok;
}

inline bool route(std::string& code)
{
    const auto start = code.find("function iterate_point(");
    const auto sort = code.find("table.sort(front,", start);
    const auto end = code.find('\r', sort);
    if (end == std::string::npos)
        return false;
    code.insert(end, " end");
    code.insert(sort, "if not xr_cs_sort_front(front) then ");
    return true;
}

inline bool simulation(std::string& code)
{
    // Keep the actual creation, registration and update of each squad intact.
    // Split only the surrounding loop and leave the stock no-spawn branch alone.
    constexpr std::string_view loop = "for i=squad_population,squad_population_max do";
    const auto from = code.find(loop);
    const auto stop = code.find("break", from);
    const auto after = code.find("\r\n\t\tend\r\n\t\tif is_spawned", stop);
    const auto assign = code.find("for k,smart_value in pairs(self.target_smart_value) do");
    if (after == std::string::npos || assign == std::string::npos || after >= assign)
        return false;

    // The existing code has already assigned all scripted targets here.
    code.insert(assign, "if xr_assign(self, squad_need_task) then return end\n");
    code.insert(after,
        "\nreturn true\nend\n"
        "if xr_wave(self, squad_population, squad_population_max, current_game_time, xr_spawn) then return end");
    code.replace(stop, 5, "return false");
    code.replace(from, loop.size(), "local function xr_spawn(a,b)\nfor i=a,b do");
    code.insert(0, helpers);
    return true;
}

inline bool prepare(std::string& code, std::string_view name, const char* data, size_t length)
{
    if (name != "sim_board" && name != "sim_faction")
        return false;
    const bool isBoard = name == "sim_board";
    if (!matches(data, length, isBoard ? board : faction))
        return false;
    // A custom distance helper or a different board may define different rules.
    if (!isBoard && (!stock("utils.script", utils) || !stock("sim_board.script", board)))
        return false;
    code.assign(data, length);
    return isBoard ? route(code) : simulation(code);
}
} // namespace CSScripts
