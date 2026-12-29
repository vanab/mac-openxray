"""Exercise macOS asset lookup and sound selection without opening a game."""
from pathlib import Path
import subprocess
import sys
import tempfile


source = Path(sys.argv[1]) / "src"


def extract(path, first, last):
    text = path.read_text()
    start = text.index(first)
    return text[start:text.index(last, start)]


with tempfile.TemporaryDirectory() as work:
    tmp = Path(work)
    (tmp / "path-case.inl").write_text(extract(source / "xrCore/LocatorAPI_defs.cpp",
        "pcstr FS_Path::_update(string_path&", "\n/*"))
    paths = tmp / "path-case-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-O2", "-Wall", "-Wextra", "-I", str(tmp),
                    str(Path(__file__).with_name("PathCaseTests.cpp")), "-o", str(paths)], check=True)
    subprocess.run([str(paths)], check=True)

    voice = source / "xrGame/sound_player.cpp"
    (tmp / "voice-range.inl").write_text(extract(source / "xrCore/LocatorAPI.h",
        "    template <typename Visit>\n    void for_each_suffix(", "#endif"))
    (tmp / "voice-files.inl").write_text(extract(voice, "void collectVoiceLines(", "\n}\n#endif"))
    (tmp / "voice-pick.inl").write_text(extract(voice,
        "const CSoundPlayer::CSoundCollection::Entry& CSoundPlayer::CSoundCollection::random(",
        "\n}\n") + "\n}\n")
    (tmp / "voice-play.inl").write_text(extract(voice,
        "    const auto& name = I->second.second->random(id);", "#else"))
    voices = tmp / "voice-tests"
    subprocess.run(["xcrun", "clang++", "-std=c++17", "-O2", "-Wall", "-Wextra", "-I", str(tmp),
                    str(Path(__file__).with_name("VoiceTests.cpp")), "-o", str(voices)], check=True)
    subprocess.run([str(voices)], check=True)
