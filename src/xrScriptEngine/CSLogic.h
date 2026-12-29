#pragma once

namespace CSScripts
{
inline constexpr char helpers[] = R"lua(local function xr_assign(faction, squads)
    if #squads == 0 or not next(faction.target_smart_value) then return false end
    local origins, goals, ordered = {}, {}, {}
    local cluster = sim_board.sim_level_cluster
    for i, squad in ipairs(squads) do
        local action = squad.current_action
        local moving = action ~= nil and action.name ~= "stay_point"
        local id = squad.smart_id
        if not id then return false end
        if moving then id = action.dest_smrt_id end
        local entry = faction.board.smarts[id]
        if not entry or not entry.smrt then return false end
        local source = entry.smrt
        local vertex = source.m_game_vertex_id
        if not vertex then return false end
        origins[3*i-2] = vertex
        origins[3*i-1] = cluster[source.smart_level] or -1
        origins[3*i] = moving and 1 or 0
    end
    for _, row in pairs(faction.target_smart_value) do
        local i = #ordered + 1
        local vertex = row.smart.m_game_vertex_id
        if not vertex or type(row.cap) ~= "number" then return false end
        ordered[i] = row
        goals[3*i-2] = vertex
        goals[3*i-1] = cluster[row.smart.smart_level] or -1
        goals[3*i] = row.cap - row.num
    end
    local matches, visited = xr_cs_assign(origins, goals)
    if not matches then return false end
    if visited then exist = true end
    for i = 1, #matches, 2 do
        local squad = squads[matches[i]]
        local goal = ordered[matches[i+1]]
        faction.squad_target_cache[squad.squad_id] = goal.smart.id
        goal.num = goal.num + 1
    end
    return true
end
-- Run only complete squads. Keep the stock timestamp until the wave
-- finishes so a save in between can resume from the actual population.
local function xr_wave(faction, first, last, now, spawn)
    if faction.player_name ~= "monster" or faction.community_player == true or last-first < 4 then
        spawn(first, last)
        return false
    end
    if not spawn(first, first+1) then return false end
    local actor, id, previous = db.actor, faction.id, faction.last_spawn_time
    local function later(index)
        local tick = time_global()
        level.add_call(function() return time_global() ~= tick end, function()
            if db.actor ~= actor or alife():object(id) ~= faction or
               not faction.board.simulation_started or faction.last_spawn_time ~= previous then
                return
            end
            -- Keep the inclusive final pair together. A saved, unfinished wave
            -- must still satisfy the original population < maximum test.
            local finish = index == last-1 and last or index
            if spawn(index, finish) and finish < last then
                later(finish+1)
            else
                faction.last_spawn_time = now
                faction:refresh()
            end
        end)
    end
    later(first+2)
    return true
end
)lua";
} // namespace CSScripts
