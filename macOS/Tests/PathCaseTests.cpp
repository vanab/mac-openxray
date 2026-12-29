// Compare the macOS path builder to the original virtual / external policy.
#include <cassert>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <set>
#include <string>

#define XR_PLATFORM_APPLE
#define R_ASSERT(condition) assert(condition)
using string_path = char[2048];
using pcstr = const char*;
void xr_strcpy(char* out, size_t cap, pcstr src)
{
    assert(std::strlen(src) < cap);
    std::strcpy(out, src);
}
void xr_strcpy(string_path& dst, pcstr src) { xr_strcpy(dst, sizeof(dst), src); }
void strconcat(size_t cap, char* out, pcstr a, pcstr b)
{
    const int n = std::snprintf(out, cap, "%s%s", a, b);
    assert(n >= 0 && size_t(n) < cap);
}
void strconcat(string_path& dst, pcstr a, pcstr b) { strconcat(sizeof(dst), dst, a, b); }
void xr_strlwr(char* s)
{
    for (; *s; ++s)
        *s = static_cast<char>(std::tolower(static_cast<unsigned char>(*s)));
}
pcstr xr_fs_strlwr(pcstr s) { return s; }

enum class FSType { External, Virtual };
struct Files
{
    std::set<std::string> disk, index;
    int probes{};
    bool exist(pcstr path, FSType type)
    {
        ++probes;
        return (type == FSType::External ? disk : index).count(path) != 0;
    }
} FS;
struct FS_Path
{
    pcstr m_Path;
    pcstr _update(string_path& dest, pcstr src) const;
};
#include "path-case.inl"

int main()
{
    const FS_Path root{"Volume/Игры/GameData/"};
    for (int flags = 0; flags < 4; ++flags)
        for (auto name : {"", "characters_voice/stalker/sos_1.ogg", "Sub/FiLE.OgG",
                 "save Мой.sav", "my game/UPPERCASE.DDS", "models\\tree.ogf"})
        {
            FS = {};
            const std::string exact = std::string(root.m_Path) + name;
            if (flags & 1) FS.index.insert(exact);
            if (flags & 2) FS.disk.insert(exact);
            string_path lower, out, alias;
            xr_strcpy(lower, name);
            xr_strlwr(lower);
            const auto expected = flags ? exact : std::string(root.m_Path) + lower;
            assert(root._update(out, name) == out && expected == out);
            xr_strcpy(alias, name);
            assert(root._update(alias, alias) == alias && expected == alias);
            if (!std::strcmp(name, lower)) assert(!FS.probes);
        }
    std::puts("macOS virtual and disk path tests passed");
}
