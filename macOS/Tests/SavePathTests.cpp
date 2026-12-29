#include "MacSavePath.h"
#include <cassert>
#include <iostream>

int main()
{
    const std::string parent = "/tmp/Мой профиль/savedgames/";
    const std::string cyrillic = "\xd0\xfb\xe6\xe8\xe9 \xeb\xe5\xf1 \xb8\xe6";
    for (const std::string ext : {".sav", ".scop", ".dds"})
    {
        const std::string expected = parent + cyrillic + ext;
        const std::string onDisk = parent + "Рыжий лес ёж" + ext;
        assert(MacSavePath::disk(expected.c_str()) == onDisk);
        std::string name = onDisk;
        assert(MacSavePath::convert(name, false) && name == expected);
        name = parent + "Рыжии\u0306 лес е\u0308ж" + ext;
        assert(MacSavePath::convert(name, false) && name == expected);
    }
    const std::string windows = "profile\\savedgames\\" + cyrillic + ".sav";
    assert(MacSavePath::disk(windows.c_str()) == "profile/savedgames/Рыжий лес ёж.sav");
    for (const std::string name : {"logs/тест.log", "savedgames/sub/файл.sav", "mysavedgames/тест.sav",
                                  "профиль/savedgames/quick.sav", "savedgames/", "имя.scop"})
    {
        assert(MacSavePath::leaf(name) == std::string::npos);
        assert(MacSavePath::disk(name.c_str()) == name);
    }
    std::string unknown = parent + "木.sav";
    assert(!MacSavePath::convert(unknown, false));
    assert(unknown == parent + "木.sav");
    std::cout << "Mac save paths passed\n";
}
