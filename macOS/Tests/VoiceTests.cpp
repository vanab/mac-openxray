// Use the real VFS range lookup, filename matcher, selection and playback path.
#include <algorithm>
#include <cassert>
#include <charconv>
#include <cctype>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <set>
#include <string>
#include <string_view>
#include <vector>

#define XR_PLATFORM_APPLE
#define VERIFY assert
using u32 = std::uint32_t;
using pcstr = const char*;
using shared_str = std::string;
using string_path = char[2048];
template <typename T> using xr_vector = std::vector<T>;
constexpr auto xr_strlen = std::strlen;
constexpr auto xr_strcpy = std::strcpy;
void xr_strlwr(char* s)
{
    for (; *s; ++s)
        *s = static_cast<char>(std::tolower(static_cast<unsigned char>(*s)));
}
template <class... Args> void xr_sprintf(string_path& dst, pcstr format, Args... args)
{
    int size = std::snprintf(dst, sizeof(dst), format, args...);
    assert(size >= 0 && size < int(sizeof(dst)));
}
void strconcat(string_path& dst, pcstr left, pcstr right) { xr_sprintf(dst, "%s%s", left, right); }

struct VFS
{
    struct file { pcstr name; };
    struct Order
    {
        bool operator()(file a, file b) const { return std::strcmp(a.name, b.name) < 0; }
    };
    std::set<file, Order> m_files;
    std::set<std::string> names, external;
    pcstr m_Path = "Game/Sounds/";
    int probes{}, rescans{};
    void check_pathes() { ++rescans; }
    VFS* get_path(pcstr path)
    {
        assert(std::strcmp(path, "$game_sounds$") == 0);
        return this;
    }
    void add(const std::string& name)
    {
        const auto* value = names.emplace(m_Path + name).first->c_str();
        m_files.insert({value});
    }
    bool exist(string_path& path, pcstr root, pcstr name, pcstr ext)
    {
        ++probes;
        xr_sprintf(path, "%s%s%s", get_path(root)->m_Path, name, ext);
        if (!names.count(path) && !external.count(path))
            xr_strlwr(path + xr_strlen(m_Path));
        return names.count(path);
    }
#include "voice-range.inl"
} FS;

#include "voice-files.inl"

struct CRandom32
{
    u32 next = 0;
    u32 random(u32 n) { return next++ % n; }
};
struct CSoundPlayer
{
    struct CSoundCollection : CRandom32
    {
        using Entry = shared_str;
        xr_vector<Entry> m_sounds;
        u32 m_last_sound_id = u32(-1);
        const Entry& random(u32 id);
    };
};
#include "voice-pick.inl"

enum { st_Effect = 1, sg_SourceType = 2 };
struct ref_sound
{
    static inline int live{}, opened{};
    static inline std::string played;
    ref_sound() { ++live; }
    ~ref_sound() { --live; }
    bool create(pcstr name, int sound, int type)
    {
        assert(sound == st_Effect && type == sg_SourceType);
        ++opened;
        played = name;
        return played != "missing";
    }
};
template <typename T> void xr_delete(T*& p) { delete p; p = nullptr; }

static void play(CSoundPlayer::CSoundCollection& sounds, u32 id)
{
    struct Single { ref_sound* m_sound; } sound_single{new ref_sound};
    std::pair<int, std::pair<int, CSoundPlayer::CSoundCollection*>> it{0, {0, &sounds}};
    auto* I = &it;
#include "voice-play.inl"
    assert(sound_single.m_sound);
    xr_delete(sound_single.m_sound);
}

static void check(pcstr name, u32 limit)
{
    xr_vector<shared_str> lines, expected;
    collectVoiceLines(name, limit, lines);
    string_path path;
    for (int i = -1; i < int(limit); ++i)
    {
        auto clip = std::string(name) + (i == -1 ? "" : std::to_string(i));
        if (FS.exist(path, "$game_sounds$", clip.c_str(), ".ogg"))
            expected.push_back(clip);
    }
    assert(lines == expected);
}

int main()
{
    for (auto file : {"v.ogg", "v0.ogg", "v00.ogg", "v01.ogg", "v3.ogg", "v10.ogg",
            "v4a.ogg", "v.ogg.ogg", "v04.ogg", "v+6.ogg", "v5.ogg.bak", "v.OGG",
            "w.ogg", "v8.OGG", "v4294967297.ogg", "V3.ogg", "V4.ogg", "v7.ogg"})
        FS.add(file);
    FS.external.emplace("Game/Sounds/V7.ogg");
    CSoundPlayer::CSoundCollection collection;
    auto& clips = collection.m_sounds;
    collectVoiceLines("v", 11, clips);
    assert((clips == xr_vector<shared_str>{"v", "v0", "v3", "v7", "v10"}));
    assert(FS.probes == 0 && FS.rescans == 1);
    collectVoiceLines("w", 1000000000, clips);
    collectVoiceLines("v", 0, clips);
    assert(clips.size() == 7 && clips[5] == "w" && clips[6] == "v");
    assert(FS.probes == 0 && ref_sound::opened == 0);
    play(collection, 2);
    assert(ref_sound::played == "v3" && ref_sound::opened == 1);
    play(collection, 0);
    assert(collection.random(u32(-1)) == "v0");
    assert(ref_sound::opened == 2 && ref_sound::live == 0);
    clips = {"missing"};
    play(collection, u32(-1));
    assert(ref_sound::live == 0);
    for (u32 n : {0u, 1u, 3u, 5u, 8u, 11u, 100u})
        for (auto prefix : {"v", "V", "absent", "w"})
            check(prefix, n);
    FS.add("v2.ogg");
    check("v", 12);
    std::puts("NPC voice index and playback tests passed");
}
