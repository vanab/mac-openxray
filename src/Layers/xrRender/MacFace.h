#pragma once
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstring>
#include <numeric>
#include <string_view>
#include <type_traits>
#include <vector>

namespace MacFace
{
inline bool classic(std::string_view texture)
{
    constexpr std::string_view prefix = "act\\act_stalker_face";
    return texture.find(prefix) == 0 && texture.find_first_not_of("0123456789", prefix.size()) == std::string_view::npos;
}

inline bool skin(std::string_view texture)
{
    return classic(texture) ||
        (texture.find("act\\act_face_") == 0 && texture.find("act\\act_face_mask") != 0);
}

// An old two-bone head and its hood may have almost, but not quite, identical
// edge positions. Preserve the hood and snap only matching skin bindings.
// Sort the clothes once instead of comparing the full meshes against each other.
template <class V>
inline void stitch(std::vector<V>& face, std::vector<V>& clothes)
{
    constexpr float tolerance = .00030f; // 0.30 mm in model space
    std::sort(clothes.begin(), clothes.end(), [](const V& a, const V& b) { return a.P.y < b.P.y; });
    for (auto& v : face)
    {
        auto it = std::lower_bound(clothes.begin(), clothes.end(), v.P.y - tolerance,
            [](const V& other, float y) { return other.P.y < y; });
        float closest = tolerance * tolerance;
        const V* match = nullptr;
        for (; it != clothes.end() && it->P.y <= v.P.y + tolerance; ++it)
        {
            if (it->matrix0 != v.matrix0 || it->matrix1 != v.matrix1 || it->w != v.w)
                continue;
            const float dx = it->P.x - v.P.x, dy = it->P.y - v.P.y, dz = it->P.z - v.P.z;
            const float distance = dx * dx + dy * dy + dz * dz;
            if (distance < closest)
            {
                closest = distance;
                match = &*it;
            }
        }
        if (match && closest > 0.f)
            v.P = match->P;
    }
}

// The legacy exporters split vertices within a smooth patch. Group only
// identical positions, UVs, indices and weights, never opposite surfaces.
template <class V>
inline int compare(const V& a, const V& b)
{
    // Packed OGF layout. Only N, T, B between the two byte ranges can differ.
    const int first = std::memcmp(&a, &b, offsetof(V, N));
    if (first)
        return first;
    constexpr size_t tail = offsetof(V, B) + sizeof(a.B);
    return std::memcmp(reinterpret_cast<const char*>(&a) + tail,
        reinterpret_cast<const char*>(&b) + tail, sizeof(V) - tail);
}

struct Direction
{
    float x = 0, y = 0, z = 0;
    Direction operator+(Direction b) const { return { x + b.x, y + b.y, z + b.z }; }
    Direction operator*(float k) const { return { x * k, y * k, z * k }; }
    float dot(Direction b) const { return x * b.x + y * b.y + z * b.z; }
    Direction cross(Direction b) const { return { y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x }; }
    Direction unit() const
    {
        const float length2 = dot(*this);
        return length2 > 1e-10f && std::isfinite(length2) ? *this * (1.f / std::sqrt(length2)) : Direction{};
    }
};

template <class Vector>
inline Direction unit(Vector v)
{
    return Direction{v.x, v.y, v.z}.unit();
}

template <class V>
inline void smooth(std::vector<V>& vertices)
{
    std::vector<size_t> order(vertices.size());
    std::iota(order.begin(), order.end(), 0);
    std::sort(order.begin(), order.end(),
        [&](size_t i, size_t j) { return compare(vertices[i], vertices[j]) < 0; });

    for (auto start = order.begin(), end = start; start != order.end(); start = end)
    {
        end = start + 1;
        while (end != order.end() && compare(vertices[*start], vertices[*end]) == 0)
            ++end;
        if (end == start + 1)
            continue;

        Direction normal, tangent, bitangent;
        bool positive = false, negative = false;
        for (auto p = start; p != end; ++p)
        {
            const auto& v = vertices[*p];
            const auto n = unit(v.N), t = unit(v.T), b = unit(v.B);
            normal = normal + n;
            tangent = tangent + t;
            bitangent = bitangent + b;
            const float hand = n.cross(t).dot(b);
            positive |= hand > .1f;
            negative |= hand < -.1f;
        }

        const auto n = normal.unit();
        if (std::any_of(start, end, [&](size_t i) { return unit(vertices[i].N).dot(n) <= .55f; }))
            continue;

        const auto t = (tangent + n * -n.dot(tangent)).unit();
        auto b = n.cross(t);
        if (b.dot(bitangent) < 0.f)
            b = b * -1.f;
        // Mirrored islands and degenerate tangents keep their own mapping.
        const bool shared = !(positive && negative) && b.dot(b) > .99f && b.dot(bitangent) > .1f;
        for (auto p = start; p != end; ++p)
        {
            auto& v = vertices[*p];
            v.N.set(n.x, n.y, n.z);
            if (shared)
            {
                v.T.set(t.x, t.y, t.z);
                v.B.set(b.x, b.y, b.z);
            }
        }
    }
}
} // namespace MacFace
