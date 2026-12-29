#pragma once
// Included in the renderer namespace after the frustum and detail types.

// All four sides of a shadow projection are evaluated together.
struct MacSidePlanes
{
    using Vector = float __attribute__((ext_vector_type(4)));
    Vector x{}, y{}, z{}, d{};
    bool active = false;

    void load(const CFrustum& face)
    {
        active = face.p_count == 4;
        if (!active)
            return;
        for (int i = 0; i != 4; ++i)
        {
            x[i] = face.planes[i].n.x;
            y[i] = face.planes[i].n.y;
            z[i] = face.planes[i].n.z;
            d[i] = face.planes[i].d;
        }
    }

    bool test(const CFrustum& face, const Fvector& c, float r) const
    {
        if (!active)
            return face.testSphere_dirty(c, r);
        const Vector distance = x * c.x + y * c.y + z * c.z + d;
        const auto outside = distance > r;
        return !__builtin_reduce_or(outside);
    }
};

// A filtered point-light list may skip packed rows. The caller has already
// checked the first slot and supplies scratch space for one full batch.
// Preserve batch boundaries and order, copying only incomplete runs.
template <typename Iterator, typename Accepted, typename Row, typename Draw>
void submitMacRows(Iterator first, Iterator last, const Accepted& accepted, const Row* rows,
    Row* scratch, unsigned capacity, const Draw& draw)
{
    unsigned used = 0;
    while (first != last)
    {
        const unsigned begin = first->rowOffset;
        unsigned end = begin + first->rowCount;
        while (++first != last && first->rowOffset == end && accepted(*first))
            end += first->rowCount;
        auto* current = rows + begin;
        unsigned count = end - begin;
        while (count != 0)
        {
            if (used == 0 && (count >= capacity || first == last))
            {
                const unsigned n = std::min(capacity, count);
                draw(current, n);
                current += n;
                count -= n;
                continue;
            }
            const unsigned take = std::min(count, capacity - used);
            std::copy_n(current, take, scratch + used);
            used += take;
            count -= take;
            current += take;
            if (used == capacity)
            {
                draw(scratch, used);
                used = 0;
            }
        }
        // A contiguous slot ended the run by failing the face test. A slot
        // after a gap has not been tested yet and might start the next run.
        if (first != last)
        {
            if (first->rowOffset == end)
                ++first;
            first = std::find_if(first, last, accepted);
        }
    }
    if (used)
        draw(scratch, used);
}
