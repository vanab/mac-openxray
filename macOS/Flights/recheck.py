#!/usr/bin/python3 -B
"""Repeat measurements affected by CPU saturation. Retain the original results."""
import argparse
import json
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.dont_write_bytecode = True

from benchmark import runtime_path, safe_json
from engine import run_one, signature, stop
from report import csv_file, generate, read_result, retry_rows
from telemetry import require, retry_plan


def idle_enough():
    """Take a fresh, independent 8 second baseline, omitting the lifetime row."""
    with subprocess.Popen(["/usr/sbin/iostat", "-w", "1", "-c", "601"], text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as child:
        samples = []
        try:
            for line in child.stdout:
                parts = line.split()
                if len(parts) < 7 or not parts[0][0].isdigit():
                    continue
                samples.append(100-int(parts[-4]))
                if len(samples) >= 9:
                    avg = sum(samples[-8:])/8
                    if avg <= 58 and max(samples[-4:]) < 80:
                        return True
                    if len(samples) % 60 == 9:
                        print(f"Ожидание спокойного интервала · CPU {avg:.0f}%", flush=True)
            return False
        finally:
            stop(child)


def pending(output, manifest):
    result = {}
    for lv, shots in manifest["plan"].items():
        initial = read_result(output / "runs" / lv, lv, shots, manifest["profile"]["previews"], False)
        items = retry_plan(initial, shots)
        if items:
            result[lv] = items
    return result


def repeat(output, runtime, game, dry=False):
    manifest = json.loads((output / "manifest.json").read_text(encoding="utf8"))
    require(manifest["identity"] == signature(runtime, game), "Сборка или архивы изменились")
    config = dict(manifest["profile"], previews=False)
    work = pending(output, manifest)
    print("Повторная проверка", len(work), "карт,", sum(len(v) for v in work.values()),"пролётов", flush=True)
    if dry or not work:
        return
    root = output / "repeat"
    root.mkdir(exist_ok=True)
    rows = []
    for lv, pairs in work.items():
        dest = root / lv
        shots = [s for _,s in pairs]
        if not (dest / "result.json").is_file():
            require(not dest.exists(), "Неполная папка повтора " + lv)
            print(time.strftime("%H:%M:%S"), lv, len(shots), "пролётов", flush=True)
            require(idle_enough(), "Не удалось дождаться снижения нагрузки. Результаты сохранены.")
            require(shutil.disk_usage(output).free > 512*1024**2, "Мало свободного места")
            temp = Path(tempfile.mkdtemp(dir=root, prefix="unfinished-"+lv+"-"))
            data = run_one(runtime, game, lv, shots, config, temp)
            safe_json(temp / "result.json", data)
            temp.rename(dest)
        result = read_result(dest, lv, shots, False)
        rows.extend(retry_rows(lv, pairs, result))
        csv_file(output / "repeat.csv", rows)
        print(f'  FPS {result["summary"]["fps"]:.2f} · CPU {result["summary"]["cpu"]}%', flush=True)
    generate(output, verify=True)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description="Повторить пролёты с высокой нагрузкой на CPU, сохранив исходные цифры")
    p.add_argument("report", type=Path)
    p.add_argument("--game", type=Path, default=Path.home() / "Games/STALKER Clear Sky")
    p.add_argument("--dry-run", action="store_true")
    args = p.parse_args()
    try:
        repeat(args.report.expanduser().resolve(), runtime_path(), args.game.expanduser().resolve(), args.dry_run)
    except (ValueError, OSError, subprocess.SubprocessError) as e:
        print(f"Ошибка — {e}", file=sys.stderr)
        sys.exit(1)
