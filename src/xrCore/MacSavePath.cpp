#include "MacSavePath.h"

#include <CoreFoundation/CFString.h>
#include <CoreFoundation/CFStringEncodingExt.h>
#include <algorithm>
#include <string>
#include <string_view>

// Russian X-Ray scripts and the VFS use Windows-1251. Cocoa and APFS
// expect UTF-8 and may return decomposed text, e.g. the letter й.
// Only translate a file component directly inside a savedgames directory.
// Paths to user profiles and all archive names keep their original bytes.
namespace MacSavePath
{
size_t leaf(std::string_view path)
{
    const size_t slash = path.find_last_of("/\\");
    constexpr std::string_view folder = "savedgames";
    if (slash == path.npos || slash < folder.size())
        return path.npos;
    const size_t start = slash - folder.size();
    if (start && path[start - 1] != '/' && path[start - 1] != '\\')
        return path.npos;
    if (path.substr(start, folder.size()) != folder)
        return path.npos;
    for (unsigned char ch : path.substr(slash + 1))
        if (ch > 127)
            return slash + 1;
    return path.npos;
}

bool convert(std::string& path, bool toDisk)
{
    const size_t start = leaf(path);
    if (start == std::string::npos)
        return true;

    const auto from = toDisk ? kCFStringEncodingWindowsCyrillic : kCFStringEncodingUTF8;
    const auto to = toDisk ? kCFStringEncodingUTF8 : kCFStringEncodingWindowsCyrillic;
    CFStringRef value = CFStringCreateWithBytes(kCFAllocatorDefault,
        reinterpret_cast<const UInt8*>(path.data() + start), CFIndex(path.size() - start), from, false);
    if (!value)
        return false;
    CFMutableStringRef text = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, value);
    CFRelease(value);
    if (!text)
        return false;
    if (!toDisk)
        CFStringNormalize(text, kCFStringNormalizationFormC);
    const CFIndex capacity = CFStringGetMaximumSizeForEncoding(CFStringGetLength(text), to) + 1;
    std::string result(size_t(capacity), '\0');
    const bool ok = CFStringGetCString(text, result.data(), capacity, to);
    CFRelease(text);
    if (ok)
        path.replace(start, std::string::npos, result.c_str());
    return ok;
}

std::string disk(const char* path)
{
    std::string result(path);
    std::replace(result.begin(), result.end(), '\\', '/');
    convert(result, true);
    return result;
}
} // namespace MacSavePath
