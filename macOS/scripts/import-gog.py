#!/usr/bin/env python3
"""Install only the single-player data of classic Russian GOG releases on macOS."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

GAMES = {
    "cop": ("Call of Pripyat", "setup_s.t.a.l.k.e.r._call_of_pripyat_2.1.0.17_gog_0.9_(77895).exe",
            ["levels/levels.db0", "levels/levels.db1",
             "localization/base_sounds.db", "localization/xefis_movies.db", "localization/xrussian.db",
             "patches/xpatch_02.db", "resources/configs.db"] +
            [f"resources/resources.db{i}" for i in range(5)]),
    "soc": ("Shadow of Chernobyl", "setup_s.t.a.l.k.e.r._shadow_of_chernobyl_2.1.0.10_gog_0.13_(russian)_(77895).exe",
            [f"gamedata.db{i}" for i in "0123456789abcd"]),
}


def installer(folder, game):
    title, name, _ = GAMES[game]
    if folder.is_file():
        choices = [folder] if folder.name.lower() == name else []
    else:
        choices = [folder / name] + list(folder.glob("S.T.A.L.K.E.R. - " + title + " */" + name))
        choices = [path for path in choices if path.is_file()]
    if len(choices) != 1:
        raise ValueError(f"Укажите папку с {name} и всеми частями .bin.")
    exe = choices[0].resolve()
    for i in range(1, 3 if game == "cop" else 2):
        part = exe.with_name(f"{exe.stem}-{i}.bin")
        if not part.is_file() or not part.stat().st_size:
            raise ValueError(f"Не найдена часть установщика {part.name}.")
    return exe


def manifest(command, exe, wanted):
    listing = subprocess.check_output(command + ["-l", "--list-sizes", "--list-checksums", str(exe)], text=True)
    found = {}
    for line in listing.splitlines():
        fields = line.split(maxsplit=3)
        if len(fields) != 4 or fields[-1] not in wanted:
            continue
        size, algorithm, checksum, name = fields
        if (name in found or algorithm != "MD5" or not re.fullmatch(r"[a-fA-F0-9]{32}", checksum)
                or not size.isdecimal() or int(size) < 9):
            raise ValueError(f"Неожиданное описание файла {name}.")
        found[name] = (int(size), checksum.lower())
    if set(wanted) != found.keys():
        raise ValueError("Не хватает архивов игры: " + ", ".join(sorted(set(wanted) - found.keys())))
    return found


def verify(file, expected):
    if file.is_symlink() or not file.is_file() or file.stat().st_size != expected[0]:
        raise ValueError(f"Неполный архив {file.name}.")
    digest = hashlib.md5()  # Match the checksum type recorded by the offline installer.
    with file.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    if digest.hexdigest() != expected[1]:
        raise ValueError(f"Не совпала контрольная сумма {file.name}.")


def compact_copy(src, target):
    # ditto can silently leave large .db files uncompressed. LZFSE through
    # afsctool also works for those files. Only touch newly imported data.
    tool = shutil.which("afsctool")
    if tool:
        src.rename(target)
        subprocess.run([tool, "-c", "-T", "LZFSE", "-m", "1500000000", "-s", "4", str(target)], check=True)
    else:
        subprocess.run(["/usr/bin/ditto", "--noclone", "--hfsCompression", str(src), str(target)], check=True)
        src.unlink()


def install(game, source, dest, compact):
    if os.path.lexists(dest):
        raise ValueError(f"Папка уже существует. Содержимое оставлено без изменений. {dest}")
    exe = installer(source, game)
    tool = shutil.which("innoextract")
    if not tool:
        raise ValueError("Установите innoextract через Homebrew.")
    cmd = [tool, "-L", "-s", "--language", "ru-RU", "--exclude-temp", "--no-extract-unknown"]
    files = manifest(cmd, exe, GAMES[game][2])
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest.parent, prefix=".openxray-import-") as tmp:
        work = Path(tmp)
        ready = work / "game"
        raw = work / "archives"
        ready.mkdir()
        pending = list(files)
        while pending:
            batch = []
            needed = 0
            # In compact mode keep at most two large uncompressed archives on disk.
            while pending and (not compact or needed + files[pending[0]][0] < 1400 * 1024 ** 2):
                path = pending.pop(0)
                batch.append(path)
                needed += files[path][0]
            if not batch:
                raise ValueError("Неожиданный размер архива.")
            extra = max(files[n][0] for n in batch) if compact else 0
            if shutil.disk_usage(work).free < needed + extra:
                raise ValueError("Недостаточно места для распаковки.")
            filters = [arg for name in batch for arg in ("-I", name)]
            subprocess.run(cmd + ["-d", str(raw), *filters, str(exe)], check=True)
            for name in batch:
                src, target = raw / name, ready / name
                if src.is_symlink() or raw.resolve() not in src.resolve().parents or not src.is_file():
                    raise ValueError(f"Не найден файл {name}.")
                target.parent.mkdir(parents=True, exist_ok=True)
                if compact:
                    compact_copy(src, target)
                else:
                    src.rename(target)
                verify(target, files[name])
                print(f"{name}  {target.stat().st_blocks * 512 / 1024**2:.1f} MiB", flush=True)
        if os.path.lexists(dest):
            raise ValueError(f"Папка уже существует. {dest}")
        ready.rename(dest)
    print(dest)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", choices=GAMES)
    parser.add_argument("source", type=Path)
    parser.add_argument("dest", nargs="?", type=Path)
    parser.add_argument("--compact", action="store_true", help="Use transparent filesystem compression on APFS.")
    args = parser.parse_args()
    dest = args.dest or Path.home() / "Games" / ("STALKER " + GAMES[args.game][0])
    try:
        install(args.game, args.source.expanduser(), dest.expanduser().absolute(), args.compact)
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        sys.exit(str(exc))


if __name__ == "__main__":
    main()
