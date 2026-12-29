// Run against the same helper used by the Lua ALife binding.
#include "MacObjectNames.h"
#include <cassert>
#include <cstdio>
#include <map>
#include <random>
#include <string>
#include <thread>

namespace
{
struct Object
{
    std::string name;
    mutable unsigned reads{};
    const char* name_replace() const
    {
        ++reads;
        return name.c_str();
    }
};
using Registry = std::map<std::uint16_t, Object*>;
using MacObjectNames::lookup;
using MacObjectNames::changed;

void scenarios()
{
    Object a{"item"}, b{"item"}, c{"Item"}, other{"item"};
    Registry current{{135, &a}, {70, &b}, {1, &c}}, second{{2, &other}};

    assert(lookup(current, "item") == &b);
    assert(lookup(current, "item") == &b && b.reads == 1);
    assert(lookup(current, "Item") == &c);
    assert(lookup(second, "item") == &other);
    assert(lookup(current, "item") == &b);
    assert(!lookup(current, "missing"));
    const auto reads = a.reads;
    assert(!lookup(current, "missing") && a.reads == reads);

    // Rename a lower ID. The previous target is still alive and still matches.
    c.name = "item";
    changed();
    assert(lookup(current, "item") == &c && !lookup(current, "Item"));
    current.erase(1);
    changed();
    assert(lookup(current, "item") == &b);
    current.erase(70);
    changed();
    assert(lookup(current, "item") == &a);
    current.emplace(70, &other);
    changed();
    assert(lookup(current, "item") == &other);
    c.name = "missing";
    current.emplace(0, &c);
    changed();
    assert(lookup(current, "missing") == &c);

    // An empty registry and then a new level reusing the same storage.
    current.clear();
    changed();
    assert(!lookup(current, "item"));
    current.emplace(70, &a);
    changed();
    assert(lookup(current, "item") == &a);
    a.name = "";
    changed();
    assert(lookup(current, "") == &a);
    a.name.assign(127, 'x');
    changed();
    assert(lookup(current, a.name.c_str()) == &a);
    for (unsigned size : {128u, 129u, 2048u})
    {
        a.name.assign(size, 'x');
        changed();
        assert(!lookup(current, std::string(127, 'x').c_str()));
        assert(lookup(current, a.name.c_str()) == &a);
    }

    // A worker can invalidate an entry before the next synchronized read.
    std::thread rename([&] { a.name = "new"; changed(); });
    rename.join();
    assert(lookup(current, "new") == &a);
}

void matchesOrderedScan()
{
    std::array<Object, 500> items{};
    Registry world;
    std::mt19937 random(293);
    for (unsigned i = 0; i < items.size(); ++i)
    {
        items[i].name = std::to_string(i % 390);
        world.emplace(i, &items[i]);
    }
    changed();
    for (unsigned i = 0; i < 25000; ++i)
    {
        if (i % 311 == 0)
        {
            const auto id = std::uint16_t(random() % items.size());
            if (i % 3 == 0)
                world.erase(id);
            else
            {
                items[id].name = std::to_string(random() % 440);
                world[id] = &items[id];
            }
            changed();
        }
        const auto key = std::to_string(random() % 450);
        Object* expected = nullptr;
        for (auto [id, object] : world)
        {
            if (object->name != key) continue;
            expected = object;
            break;
        }
        assert(lookup(world, key.c_str()) == expected);
        assert(lookup(world, key.c_str()) == expected);
    }
}
} // namespace

int main()
{
    scenarios();
    matchesOrderedScan();
    std::puts("ALife name cache passed duplicate names, misses, renames, ID reuse and 50000 ordered comparisons");
}
