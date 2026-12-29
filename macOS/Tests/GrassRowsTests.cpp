// Compare the scalar XR sphere test and the packed shadow rows used on macOS.
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <random>
#include <vector>

struct Fvector
{
    float x, y, z;
    float dotproduct(const Fvector& v) const { return x * v.x + y * v.y + z * v.z; }
};

struct CFrustum
{
    struct Plane
    {
        Fvector n;
        float d;
        float classify(const Fvector& v) const { return n.dotproduct(v) + d; }
    };
    Plane planes[6];
    size_t p_count = 4;
    __attribute__((noinline)) bool testSphere_dirty(const Fvector& c, float r) const
    {
        for (size_t i = p_count; i; --i)
            if (planes[i - 1].classify(c) > r)
                return false;
        return true;
    }
};

#include "MacGrassRows.h"

void checkSides(std::mt19937& rng)
{
    std::uniform_real_distribution<float> p(-800, 800), c(-1, 1);
    CFrustum face{};
    MacSidePlanes sides;
    for (unsigned f = 0; f < 25000; ++f)
    {
        for (auto& plane : face.planes)
            plane = {{ c(rng), c(rng), c(rng) }, p(rng)};
        face.p_count = f % 147 == 0 ? 6 : 4;
        sides.load(face);
        assert(sides.active == (face.p_count == 4));
        for (unsigned j = 0; j < 20; ++j)
        {
            Fvector center{ p(rng), p(rng), p(rng) };
            float edge = face.planes[0].classify(center);
            for (unsigned i = 1; i < face.p_count; ++i)
                edge = std::max(edge, face.planes[i].classify(center));
            for (float radius : { edge, std::nextafter(edge, -1.e9f), std::nextafter(edge, 1.e9f), 1.5f })
                assert(sides.test(face, center, radius) == face.testSphere_dirty(center, radius));
        }
    }
}

struct Slot
{
    unsigned rowOffset, rowCount;
    bool take;
};

void checkRows(std::mt19937& rng)
{
    std::vector<unsigned> rows(180000), scratch(4096 * 4), expected;
    for (auto& x : rows)
        x = rng();
    for (unsigned t = 0; t < 10000; ++t)
    {
        std::vector<Slot> test;
        unsigned offset = rng() % 2400, used = 0;
        const unsigned cap = (t % 3 == 0 ? 4096 : t % 3 == 1 ? 192 : 61) * 4, n = rng() % 200;
        expected.clear();
        for (unsigned i = 0; i < n; ++i)
        {
            // A light's influence sphere can omit a run of packed slots
            // even if the slots on both sides pass this face's frustum.
            if (t % 4 != 0 && rng() % 3 == 0)
                offset += 4 * (1 + rng() % 64);
            const unsigned count = (rng() % 128) * 4;
            const bool accept = rng() % 5 >= t % 6;
            if (accept)
                expected.insert(expected.end(), rows.data() + offset, rows.data() + offset + count);
            test.push_back({ offset, count, accept });
            offset += count;
        }
        unsigned checks = 0;
        auto accept = [&](const Slot& s) { ++checks; return s.take; };
        const auto first = std::find_if(test.begin(), test.end(), accept);
        submitMacRows(first, test.end(), accept, rows.data(), scratch.data(), cap,
            [&](const unsigned* q, unsigned count)
            {
                assert(count && count == std::min(cap, unsigned(expected.size()) - used));
                assert(std::equal(q, q + count, expected.data() + used));
                used += count;
            });
        assert(used == expected.size() && checks == n);
    }
}

int main()
{
    std::mt19937 rng(17381);
    checkSides(rng);
    checkRows(rng);
    std::puts("Grass shadow tests passed for 2 million spheres and 10000 slot sequences");
}
