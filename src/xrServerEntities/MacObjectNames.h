#pragma once
#include <array>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <functional>
#include <string_view>

namespace MacObjectNames
{
// Invalidate lookups on every registry edit and rename, including a change
// that gives an earlier ID the same name. The registry owns all object data.
inline std::atomic<std::uint64_t> revision{1};

inline void changed()
{
    revision.fetch_add(1, std::memory_order_relaxed);
}

template <class Registry>
auto lookup(const Registry& objects, const char* name) -> typename Registry::mapped_type
{
    if (!name) return nullptr;

    // Cache IDs only. Resolve them in the current registry on every hit.
    // Lua can ask about a missing object repeatedly as a quest progresses.
    struct Entry
    {
        std::uint64_t epoch;
        std::uintptr_t owner;
        typename Registry::key_type id;
        bool found;
        char key[128];
    };
    static thread_local std::array<Entry, 128> recent{};
    const auto epoch = revision.load(std::memory_order_relaxed);
    const auto owner = reinterpret_cast<std::uintptr_t>(&objects);
    const std::string_view key(name);
    Entry* entry = nullptr;
    if (key.size() < sizeof(Entry::key))
    {
        entry = &recent[std::hash<std::string_view>{}(key) % recent.size()];
        if (entry->epoch == epoch && entry->owner == owner && std::strcmp(entry->key, name) == 0)
        {
            if (!entry->found) return nullptr;
            const auto it = objects.find(entry->id);
            if (it != objects.end()) return it->second;
        }
    }

    // Retain the original ordered search and case-sensitive comparison.
    // In particular, two objects may share a name.
    auto it = objects.begin();
    for (; it != objects.end(); ++it)
    {
        const auto* candidate = it->second->name_replace();
        if (candidate && std::strcmp(candidate, name) == 0)
            break;
    }
    const bool found = it != objects.end();
    if (entry)
    {
        std::memcpy(entry->key, name, key.size() + 1);
        entry->owner = owner;
        entry->found = found;
        if (found) entry->id = it->first;
        entry->epoch = epoch;
    }
    return found ? it->second : nullptr;
}
} // namespace MacObjectNames
