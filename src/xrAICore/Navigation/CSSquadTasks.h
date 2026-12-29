#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

// Clear Sky's assignment selects the first entry after *each* sort, including ties.
// Match the partition and swaps of the pinned LuaJIT src/lib_table.c auxsort (MIT,
// Copyright (C) 2005-2021 Mike Pall; Copyright (C) 1994-2008 Lua.org, PUC-Rio).
namespace CSSquadTasks
{
template <typename T, typename Key>
void sortLikeLua(T* data, int size, Key key)
{
    // Recurse into the smaller half and handle the other half in place.
    while (size > 1)
    {
        const int last = size - 1;
        if (key(data[last]) < key(data[0]))
            std::swap(data[0], data[last]);
        if (size == 2)
            return;
        const int mid = last / 2;
        if (key(data[mid]) < key(data[0]))
            std::swap(data[mid], data[0]);
        else if (key(data[last]) < key(data[mid]))
            std::swap(data[mid], data[last]);
        if (size == 3)
            return;

        std::swap(data[mid], data[last - 1]);
        const double pivot = key(data[last - 1]);
        int low = 0, high = last - 1;
        for (;;)
        {
            while (key(data[++low]) < pivot) {}
            while (pivot < key(data[--high])) {}
            if (high < low)
                break;
            std::swap(data[low], data[high]);
        }
        std::swap(data[low], data[last - 1]);
        if (low < last - low)
        {
            sortLikeLua(data, low, key);
            data += low + 1;
            size = last - low;
        }
        else
        {
            sortLikeLua(data + low + 1, last - low, key);
            size = low;
        }
    }
}

struct Site
{
    int vertex;
    int cluster;
    double value; // Travel penalty for a squad, remaining capacity for a target.
};

struct Match
{
    int squad, target;
};

// All indices refer to the original Lua iteration order. No state survives a call.
template <typename Distance>
bool assign(const std::vector<Site>& squads, const std::vector<Site>& goals,
    Distance distance, std::vector<Match>& matches)
{
    struct Candidate
    {
        double cost;
        int squad;
    };
    struct Row
    {
        int goal;
        int count;
        Candidate* entries;
        double capacity;
    };
    std::vector<Candidate> entries;
    std::vector<Row> rows;
    entries.reserve(goals.size() * squads.size());
    rows.reserve(goals.size());
    for (int j = 0; j < int(goals.size()); ++j)
    {
        const auto& goal = goals[j];
        const auto offset = entries.size();
        for (int i = 0; i < int(squads.size()); ++i)
        {
            const auto& squad = squads[i];
            if (squad.cluster == goal.cluster)
                entries.push_back({ double(distance(squad.vertex, goal.vertex)) + squad.value, i });
        }
        const int count = int(entries.size() - offset);
        if (!count)
            continue;
        auto* first = entries.data() + offset;
        sortLikeLua(first, count, [](const Candidate& e) { return e.cost; });
        rows.push_back({ j, count, first, goal.value });
    }

    const bool hadRows = !rows.empty();
    while (!rows.empty())
    {
        sortLikeLua(rows.data(), int(rows.size()), [](const Row& r) { return r.entries[0].cost; });
        auto& best = rows.front();
        if (best.capacity <= 0)
        {
            rows.erase(rows.begin());
            continue;
        }
        const int selected = best.entries[0].squad;
        matches.push_back({ selected, best.goal });
        if (--best.capacity <= 0)
            rows.erase(rows.begin());

        // The original table.remove(t, nil) drops the last candidate when a
        // different cluster does not contain the selected squad. Keep this rule.
        for (auto& row : rows)
        {
            auto* first = row.entries;
            auto* end = first + row.count;
            auto* it = std::find_if(first, end, [selected](const Candidate& c) { return c.squad == selected; });
            if (it != end)
                std::move(it + 1, end, it);
            --row.count;
        }
        rows.erase(std::remove_if(rows.begin(), rows.end(), [](const Row& r) { return !r.count; }), rows.end());
    }
    return hadRows;
}
} // namespace CSSquadTasks
