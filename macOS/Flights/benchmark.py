#!/usr/bin/python3 -B
"""OpenXRay Clear Sky · background flight benchmark for macOS."""
import argparse
import datetime as dt
import json
import math
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.dont_write_bytecode = True

from engine import run_one, screen, signature
from telemetry import ROOT, WEATHER, at, path_length, require

VERSION = 1


def safe_json(path, data):
    with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False, encoding="utf8") as f:
        json.dump(data, f, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
        f.write("\n")
    os.replace(f.name, path)


def catalog():
    data = json.loads((ROOT / "routes.json").read_text(encoding="utf8"))
    maps = {lv["id"]: lv for lv in data}
    require(len(maps) == len(data), "Повтор карты в каталоге")
    for level, info in maps.items():
        require(re.fullmatch("[a-z0-9_]+", level), "Недопустимое имя уровня")
        require([s["id"] for s in info["routes"]] == ["A", "B", "C"], "Ожидаются три маршрута")
        for route in info["routes"]:
            rail = route["rail"]
            require(len(rail) == 5 and all(len(p) == 3 and all(math.isfinite(v) and abs(v) < 5000 for v in p)
                                            for p in rail), "Неожиданные координаты камеры")
            require(path_length(rail) > 1, "Нулевая длина маршрута")
            for i in range(101):
                t = i / 100
                pos = at(rail, t)
                aim = [(1 - t) * a + t * b for a, b in zip(rail[3], rail[4])]
                require(math.hypot(pos[0] - aim[0], pos[2] - aim[2]) > .2, "Вертикальная камера")
    return maps


def parse_list(arg, allowed):
    if arg == "all":
        return list(allowed)
    values = list(dict.fromkeys(t.strip() for t in arg.split(",")))
    unknown = set(values) - set(allowed)
    require(not unknown, "Неверное значение " + ", ".join(sorted(unknown)) + ". Доступные значения покажет --list")
    return values


def build_plan(maps, selection, conditions, routes, seconds, warmup):
    """Rotate conditions by level to reduce systematic effects of warm caches."""
    result = {}
    for lv in selection:
        choices = [w for w in conditions if lv in WEATHER[w].get("only", [lv])]
        if not choices:
            continue
        n = list(maps).index(lv) % len(choices)
        shots = []
        for weather in choices[n:] + choices[:n]:
            for r in maps[lv]["routes"]:
                if r["id"] not in routes:
                    continue
                shots.append({"route": r["id"], "rail": r["rail"], "weather": weather,
                              "seconds": seconds, "warmup": max(4., warmup) if not shots else warmup})
        result[lv] = shots
    require(result, "Выбранный погодный профиль недоступен на этих уровнях")
    return result


def args_parser():
    parser = argparse.ArgumentParser(description="Фоновые пролёты Clear Sky 1.5.10 на встроенном экране Mac.")
    parser.add_argument("--list", action="store_true", help="список карт и сценариев")
    parser.add_argument("--game", type=Path, default=Path.home() / "Games/STALKER Clear Sky", help="папка данных игры")
    parser.add_argument("--map", default="all", help="код карты, несколько кодов через запятую или all")
    parser.add_argument("--weather", default="all", help="код погоды, несколько кодов через запятую или all")
    parser.add_argument("--route", default="all", help="любой набор из A,B,C")
    parser.add_argument("--seconds", type=float, default=10., help="длительность каждого полёта, от 1 до 90 с")
    parser.add_argument("--warmup", type=float, default=2.5, help="прогрев от 1 до 20 с, первый в локации минимум 4 с")
    parser.add_argument("--scale", type=int, default=75, choices=range(50, 101), metavar="50–100",
                        help="масштаб рендера в процентах")
    parser.add_argument("--distance", choices=("far", "extended", "standard"), default="far", help="дальность")
    cap = parser.add_mutually_exclusive_group()
    cap.add_argument("--uncapped", dest="uncapped", action="store_true", help="без ограничения FPS (по умолчанию)")
    cap.add_argument("--cap60", dest="uncapped", action="store_false", help="ограничить частоту до 60 FPS")
    parser.set_defaults(uncapped=True)
    parser.add_argument("--wait-for-cpu", action="store_true",
                        help="дать высокой фоновой загрузке CPU снизиться перед следующей картой")
    parser.add_argument("--no-previews", action="store_true", help="пропустить кадры для отчёта")
    parser.add_argument("--output", type=Path, help="новая папка отчёта")
    parser.add_argument("--resume", action="store_true", help="продолжить тот же план в указанной папке")
    parser.add_argument("--dry-run", action="store_true", help="проверить ресурсы и конфигурацию без запуска")
    parser.add_argument("--report", type=Path, help="заново собрать отчёт по уже пройденным картам")
    return parser


def runtime_path():
    bundled = ROOT / "runtime"
    return bundled if bundled.is_dir() else ROOT.parents[1] / "dist/FlightBench/runtime"


def job(args, maps, runtime):
    game = args.game.expanduser().resolve()
    require(1 <= args.seconds <= 90 and 1 <= args.warmup <= 20, "Неверная длительность")
    selection = parse_list(args.map, maps)
    conditions = parse_list(args.weather, WEATHER)
    routes = parse_list(args.route, ("A", "B", "C"))
    plan = build_plan(maps, selection, conditions, routes, args.seconds, args.warmup)
    display = screen(args.scale)
    identity = signature(runtime, game)
    preset = dict(scale=args.scale, distance=args.distance, uncapped=args.uncapped,
                  previews=not args.no_previews, render=display["render"], surface=display["surface"])
    chip = subprocess.check_output(["/usr/sbin/sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    host = {"chip": chip, "macOS": platform.mac_ver()[0], "cores": os.cpu_count()}
    return game, {"format": VERSION, "profile": preset, "identity": identity, "host": host, "plan": plan,
                  "maps": [maps[lv] for lv in plan],
                  "conditions": [WEATHER[key] for key in conditions if any(lv in WEATHER[key].get("only", [lv])
                                                                          for lv in plan)]}


def initialize(path, manifest, resume):
    info = path / "manifest.json"
    if resume:
        saved = json.loads(info.read_text(encoding="utf8"))
        require(saved == manifest, "План, компьютер или сборка изменились. Создайте новый отчёт.")
        require((path / "runs").is_dir(), "В папке нет каталога запусков")
        return
    require(not path.exists() or (path.is_dir() and not any(path.iterdir())),
            "Папка должна быть пустой. Для продолжения используйте --resume с прежними параметрами.")
    path.mkdir(parents=True, exist_ok=True)
    (path / "runs").mkdir()
    safe_json(info, manifest)


def wait_for_cpu():
    # Ignore the first row (system lifetime). Probe only aggregate activity.
    proc = subprocess.Popen(["/usr/sbin/iostat", "-w", "1", "-c", "601"],
                            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    try:
        samples = []
        for line in proc.stdout:
            cols = line.split()
            if len(cols) < 7 or not cols[0][0].isdigit():
                continue
            samples.append(100-int(cols[-4]))
            if len(samples) >= 5:
                busy = sum(samples[-4:])/4
                if busy < 80:
                    return
                if len(samples) % 60 == 5:
                    print(f"CPU {busy:.0f}%, ожидаю снижения нагрузки перед замером", flush=True)
    finally:
        if proc.poll() is None:
            proc.terminate()
        proc.wait()
        proc.stdout.close()


def main(argv=None):
    args = args_parser().parse_args(argv)
    if args.report:
        from report import generate
        generate(args.report.expanduser().resolve(), verify=True)
        return 0
    maps = catalog()
    if args.list:
        for lv, entry in maps.items():
            print(f'{lv:23} {entry["title"]}')
        print()
        for key, w in WEATHER.items():
            print(f'{key:12} {w["time"]}  {w["title"]}', ", ".join(w.get("only", [])))
        return 0
    require(sys.platform == "darwin", "Сборка работает на Mac с Apple Silicon")
    require(not args.resume or args.output, "Для продолжения укажите --output")
    runtime = runtime_path()
    game, manifest = job(args, maps, runtime)
    plan = manifest["plan"]
    profile = manifest["profile"]
    n = sum(map(len, plan.values()))
    total = sum(s["seconds"] + s["warmup"] + (.25 if profile["previews"] else 0)
                for shots in plan.values() for s in shots)
    target = " × ".join(map(str, profile["render"]))
    limit = "без лимита FPS" if args.uncapped else "лимит 60 FPS"
    print(f"Карт {len(plan)} · пролётов {n} · {target} ({args.scale}%) · {limit}"
          f" · минимум {total/60:.1f} мин без загрузок", flush=True)
    if args.dry_run:
        return 0
    stamp = dt.datetime.now().strftime("%Y-%m-%d-%H%M%S")
    output = (args.output or (Path.home() / "Documents" / f"OpenXRay-Flights-{stamp}")).expanduser().resolve()
    require(output != game and game not in output.parents, "Папку результатов нужно разместить вне каталога игры")
    initialize(output, manifest, args.resume)
    from report import generate
    for number, (level, shots) in enumerate(plan.items(), 1):
        folder = output / "runs" / level
        if (folder / "result.json").is_file():
            require(args.resume, "Обнаружен предыдущий результат")
            print(f"[{number}/{len(plan)}] {level} уже готов", flush=True)
            continue
        if args.wait_for_cpu:
            wait_for_cpu()
        require(shutil.disk_usage(output).free > 512 * 1024**2, "Мало свободного места")
        pending = Path(tempfile.mkdtemp(dir=output / "runs", prefix="unfinished-" + level + "-"))
        print(time.strftime("%H:%M:%S"), f"[{number}/{len(plan)}] {level} · {len(shots)} пролётов", flush=True)
        try:
            result = run_one(runtime, game, level, shots, profile, pending)
            safe_json(pending / "result.json", result)
            pending.rename(folder)
        except BaseException:
            print(f"Диагностика сохранена в {pending}", file=sys.stderr)
            raise
        summary = result["summary"]
        print(f'  {summary["frames"]} кадров · {summary["fps"]:.2f} FPS · p99 {summary["p99"]:.2f} мс'
              f' · CPU {summary["cpu"]}% · скрытое окно проверено', flush=True)
        generate(output, quiet=True)
    generate(output, verify=True)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        print("Прервано. Готовые карты сохранены, для продолжения используйте --resume.", file=sys.stderr)
        sys.exit(130)
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        print(f"Ошибка — {error}", file=sys.stderr)
        sys.exit(1)
