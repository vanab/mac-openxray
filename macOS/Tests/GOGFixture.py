"""Tiny stored RAR fixture. Uses invented database chunks, no game data."""
from pathlib import Path
import struct
import sys
import zlib


def block(kind, flags=0, fields=b""):
    header = struct.pack("<BHH", kind, flags, len(fields) + 7) + fields
    return struct.pack("<H", zlib.crc32(header) & 0xffff) + header


def record(name, data):
    path = name.replace("/", "\\").encode("ascii")
    fields = struct.pack("<IIBIIBBHI", len(data), len(data), 2, zlib.crc32(data),
                         0x52210000, 20, 0x30, len(path), 32)
    return block(0x74, 0x8000, fields + path) + data


def fixture():
    data = struct.pack("<IIBIIB", 0, 1, 65, 0x80000001, 1, 66)
    paths = [f"game/{d}/{d}.db{i}" for d in ("levels", "resources") for i in range(3)]
    maps = ("agroprom atp autostation bath darkvalley factory firestation garbage limansk "
            "lost_village military_1 military_2 pool railroad rembasa rostok sport_center training_camp workshop")
    paths += [f"game/mp/mp_{name}.db" for name in maps.split()]
    paths += ["game/resources/configs.db", "game/patches/xpatch_10.db", "game/languages/Ge/xgerman.db",
              "game/languages/Ru/xrussian.db", "support/add/xenglish.db",
              "game/languages/Pl/xpolish_mpck0.db", "game/languages/Pl/xpolish_p_patch.db"]
    # These must never be published by the importer.
    paths += ["game/bin/xrEngine.exe", "game/gamedata/scripts/extra.script", "game/savedgames/ignored.sav",
              "game/resources/extra.db", "game/user.ltx"]
    archive = b"Rar!\x1a\x07\x00" + block(0x73, fields=bytes(6))
    return archive + b"".join(record(path, data) for path in paths) + block(0x7b)


if __name__ == "__main__":
    with Path(sys.argv[1]).open("xb") as stream:
        stream.write(fixture())
