// Called once per embedded child during model loading. The archive reader
// can be read-only and shared by the loader, so only edit a temporary copy.
namespace MacFace
{
static std::string_view texture(const IReader& mesh)
{
    IReader reader(mesh.begin(), mesh.length());
    bool compressed = false;
    const auto size = reader.find_chunk(OGF_TEXTURE, &compressed);
    if (compressed || !size || size > reader.length() - reader.tell())
        return {};
    const char* name = static_cast<const char*>(reader.pointer());
    return {name, strnlen(name, size)};
}

static bool vertices(IReader& reader, u32& format, u32& count, size_t& bytes)
{
    bool compressed = false;
    const auto size = reader.find_chunk(OGF_VERTICES, &compressed);
    if (compressed || size < 8 || size > reader.length() - reader.tell())
        return false;
    format = reader.r_u32();
    count = reader.r_u32();
    bytes = size - 8;
    return count > 0;
}

static void joinHood(std::vector<vertBoned2W>& face, const IReader& parts)
{
    IReader siblings(parts.begin(), parts.length());
    std::vector<vertBoned2W> clothes;
    for (u32 index = 0; ; ++index)
    {
        auto* mesh = siblings.open_chunk(index);
        if (!mesh)
            break;
        const auto name = texture(*mesh);
        u32 format, count;
        size_t bytes;
        if (name.find("act\\act_stalker") == 0 && !classic(name) &&
            vertices(*mesh, format, count, bytes) && (format == OGF_VERTEXFORMAT_FVF_2L || format == 2) &&
            bytes == size_t(count) * sizeof(vertBoned2W))
        {
            const auto first = clothes.size();
            clothes.resize(first + count);
            std::memcpy(clothes.data() + first, mesh->pointer(), count * sizeof(vertBoned2W));
        }
        mesh->close();
    }
    if (!clothes.empty())
        stitch(face, clothes);
}

template <class V>
static std::vector<char> prepare(IReader& reader, const IReader& parts, u32 count, size_t bytes)
{
    if (bytes != size_t(count) * sizeof(V))
        return {};
    std::vector<V> data(count);
    std::memcpy(data.data(), reader.pointer(), count * sizeof(V));
    if constexpr (std::is_same_v<V, vertBoned2W>)
        joinHood(data, parts);
    smooth(data);

    std::vector<char> copy(reader.length());
    std::memcpy(copy.data(), reader.begin(), copy.size());
    std::memcpy(copy.data() + reader.tell(), data.data(), count * sizeof(V));
    return copy;
}

static std::vector<char> prepare(const IReader& mesh, const IReader& parts)
{
    if (!skin(texture(mesh)))
        return {};
    IReader reader(mesh.begin(), mesh.length());
    u32 format, count;
    size_t bytes;
    if (!vertices(reader, format, count, bytes))
        return {};
    switch (format)
    {
    case 2:
    case OGF_VERTEXFORMAT_FVF_2L:
        return prepare<vertBoned2W>(reader, parts, count, bytes);
    case 3:
    case OGF_VERTEXFORMAT_FVF_3L:
        return prepare<vertBoned3W>(reader, parts, count, bytes);
    case 4:
    case OGF_VERTEXFORMAT_FVF_4L:
        return prepare<vertBoned4W>(reader, parts, count, bytes);
    default:
        return {};
    }
}
} // namespace MacFace
