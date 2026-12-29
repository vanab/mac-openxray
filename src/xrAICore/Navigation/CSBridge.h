#pragma once
#include "CSSquadTasks.h"
#include <lua.hpp>

namespace CSSquadTasks
{
// Read flat arrays of vertex, cluster and penalty/capacity. Use raw access only.
// Unexpected input returns nil to run the unchanged Lua implementation.
template <typename Valid>
bool readSites(lua_State* L, int slot, std::vector<Site>& out, Valid valid)
{
    if (lua_type(L, slot) != LUA_TTABLE)
        return false;
    const auto n = lua_objlen(L, slot);
    if (n % 3 || n > 3 * 512)
        return false;
    out.reserve(n / 3);
    for (int i = 0; i < int(n); i += 3)
    {
        for (int k = 1; k <= 3; k++)
            lua_rawgeti(L, slot, i + k);
        const bool numeric = lua_type(L, -3) == LUA_TNUMBER && lua_type(L, -2) == LUA_TNUMBER &&
            lua_type(L, -1) == LUA_TNUMBER;
        const double vertex = lua_tonumber(L, -3);
        const double cluster = lua_tonumber(L, -2);
        const double value = lua_tonumber(L, -1);
        lua_pop(L, 3);
        if (!numeric || !(vertex >= 0 && vertex <= 65535 && int(vertex) == vertex) ||
            !(cluster >= -1 && cluster <= 65535 && int(cluster) == cluster) ||
            !std::isfinite(value) || !valid(int(vertex)))
            return false;
        out.push_back({int(vertex), int(cluster), value});
    }
    return true;
}

template <typename Graph>
int solve(lua_State* L, const Graph& graph)
{
    std::vector<Site> squads, goals;
    const auto valid = [&](int v) { return graph.valid_vertex_id(v); };
    if (!readSites(L, 1, squads, valid) || !readSites(L, 2, goals, valid))
        return 0;
    std::vector<Match> matches;
    const bool any = assign(squads, goals, [&](int a, int b)
    {
        const auto from = graph.vertex(a)->game_point();
        const auto to = graph.vertex(b)->game_point();
        return from.distance_to(to);
    }, matches);
    lua_createtable(L, int(matches.size()) * 2, 0);
    int count = 0;
    for (const Match& m : matches)
    {
        lua_pushinteger(L, m.squad + 1);
        lua_rawseti(L, -2, ++count);
        lua_pushinteger(L, m.target + 1);
        lua_rawseti(L, -2, ++count);
    }
    lua_pushboolean(L, any);
    return 2;
}
} // namespace CSSquadTasks


namespace CSSquadTasks
{
// The route finder repeatedly sorts an array of plain tables by .value.
// Root the original entries on the Lua stack until every key was validated.
// All failure paths leave the input untouched for the stock Lua fallback.
inline int sortFront(lua_State* L)
{
    struct Node { double value; int slot; };
    Node nodes[256];
    if (lua_gettop(L) != 1 || !lua_istable(L, 1))
        return 0;
    const auto n = lua_objlen(L, 1);
    if (n > 256 || !lua_checkstack(L, int(n) + 2))
        return 0;
    for (int i = 0; i < int(n); ++i)
    {
        lua_rawgeti(L, 1, i+1);
        if (!lua_istable(L, -1))
            return 0;
        lua_pushliteral(L, "value");
        lua_rawget(L, -2);
        if (lua_type(L, -1) != LUA_TNUMBER)
            return 0;
        nodes[i] = { lua_tonumber(L, -1), i+2 };
        lua_pop(L, 1);
    }
    sortLikeLua(nodes, int(n), [](const Node& node) { return node.value; });
    for (int i = 0; i < int(n); ++i)
    {
        if (nodes[i].slot == i+2)
            continue;
        lua_pushvalue(L, nodes[i].slot);
        lua_rawseti(L, 1, i+1);
    }
    lua_pushboolean(L, 1);
    return 1;
}
} // namespace CSSquadTasks
