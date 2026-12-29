#!/usr/bin/python3 -B
"""Explicit fullscreen playback. This program never runs the background suite."""
import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True

from benchmark import build_plan, catalog, parse_list, runtime_path
from engine import command, plan_text, screen, stop, workspace
from telemetry import WEATHER, require

DEFAULT_MAPS = "escape,red_forest,agroprom"
PRESENTATION = {
    "escape": ["B:dawn", "C:day", "A:sunset"],
    "red_forest": ["A:dawn", "C:rain", "B:sunset"],
    "agroprom": ["C:day", "B:dawn", "A:sunset"],
}


def playlist(maps, levels, seconds, weather=None):
    out = {}
    for lv in levels:
        default = ["A:inside", "B:day", "C:inside"] if lv == "agroprom_underground" else [
            "A:dawn", "B:rain", "C:sunset"]
        items = []
        for cue in PRESENTATION.get(lv, default):
            letter, key = cue.split(":")
            selected = weather or key
            require(lv in WEATHER[selected].get("only", [lv]), f"Профиль {selected} недоступен на {lv}")
            shot = build_plan(maps, [lv], [selected], [letter], seconds, 1)[lv][0]
            items.append(dict(shot, warmup=.7 if items else 1.5))
        out[lv] = items
    return out


def playback_command(exe, level, counter):
    args = command(exe, level, {"distance": "far", "uncapped": True})
    args[args.index("-mac_bench")] = "-mac_showflight"
    if counter:
        args[args.index("-mac_nocounter")] = "-mac_counter"
    return args


def show(runtime, game, exe, level, shots, scale, counter):
    display = screen(scale)
    with tempfile.TemporaryDirectory(prefix="oxr-show-", dir="/tmp") as name:
        cwd = Path(name)
        workspace(cwd, game, runtime, plan_text(level, shots, False))
        args = playback_command(exe, level, counter)
        env = {k: v for k, v in os.environ.items() if not k.startswith(("SDL_", "OPENXRAY_", "ALSOFT_"))}
        env.update(ALSOFT_DRIVERS="null", OPENXRAY_DISPLAY_ORIGIN=display["origin"],
                   OPENXRAY_RENDER_PERCENT=str(display["percent"]))
        log = cwd / "presentation.log"
        with log.open("xb") as stream:
            child = subprocess.Popen(args, cwd=cwd, stdin=subprocess.DEVNULL, stdout=stream, stderr=subprocess.STDOUT,
                                     env=env, start_new_session=True)
            try:
                status = child.wait(timeout=100+sum(s["seconds"] for s in shots))
            finally:
                stop(child)
        text = log.read_bytes().decode("utf8", errors="replace")
        require(status == 0, f"Движок завершился с кодом {status}")
        for line in text.splitlines():
            if line.startswith("* Mac flight ") and " FPS" in line:
                print(line, flush=True)
        return ("* Mac show finished." in text and "fullscreen 1, focus 1" in text
                and "hidden 0, focus 1, grabbed 0" in text)


def main(argv=None):
    parser = argparse.ArgumentParser(description="Полноэкранный показ Clear Sky. Esc завершает весь показ.")
    parser.add_argument("--map", default=DEFAULT_MAPS, help="уровни через запятую")
    parser.add_argument("--game", type=Path, default=Path.home() / "Games/STALKER Clear Sky")
    parser.add_argument("--weather", choices=list(WEATHER), help="одна погода для всех участков")
    parser.add_argument("--seconds", type=float, default=12., help="секунд на каждый участок")
    parser.add_argument("--scale", type=int, default=75, choices=range(50,101), metavar="50–100")
    parser.add_argument("--no-counter", action="store_true", help="скрыть показатель FPS")
    parser.add_argument("--dry-run", action="store_true", help="показать план без открытия окна")
    args = parser.parse_args(argv)
    require(1 <= args.seconds <= 90, "Допустимая длительность от 1 до 90 с")
    maps = catalog()
    levels = parse_list(args.map, maps)
    plan = playlist(maps, levels, args.seconds, args.weather)
    game = args.game.expanduser().resolve()
    for folder in ("levels", "resources"):
        require(any((game / folder).glob("*.db*")), "Не найдены архивы " + folder)
    runtime = runtime_path()
    exe = runtime / "MacOS/FlightPlayer"
    if not exe.exists():
        exe = runtime / "MacOS/xr_3da"
    require(b"Mac visible flight display" in exe.read_bytes(), "Нужна версия с полноэкранным показом")
    render = " × ".join(map(str, screen(args.scale)["render"]))
    print(f"Полноэкранный показ · Extreme · {render} ({args.scale}%) · без лимита FPS", flush=True)
    for level, shots in plan.items():
        cues = [s["route"] + " · " + WEATHER[s["weather"]]["title"] for s in shots]
        print(maps[level]["title"], " / ".join(cues), flush=True)
        if args.dry_run:
            continue
        if not show(runtime, game, exe, level, shots, args.scale, not args.no_counter):
            print("Показ остановлен", flush=True)
            break


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(130)
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        print(f"Ошибка — {error}", file=sys.stderr)
        sys.exit(1)
