#pragma once
#include <string>
#include <string_view>

namespace MacSavePath
{
size_t leaf(std::string_view path);
bool convert(std::string& path, bool toDisk);
std::string disk(const char* path);
}
