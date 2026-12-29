"""Isolated, background-only runner for the Apple Silicon build."""
import csv
import ctypes as c
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
import time
from pathlib import Path

from telemetry import WEATHER, require, trial

PROFILE = ("rs_always_active on\nrs_v_sync off\nsnd_volume_eff 0\nsnd_volume_music 0\n"
           "keypress_on_start 0\nvid_mode 1280x720\nvid_window_mode st_opt_windowed\n")
ARCHIVES = ("levels", "resources", "patches", "localization")


def screen(scale):
    """Follow the launcher's built-in display and Retina sizing rules."""
    class Rect(c.Structure):
        _fields_ = [(k, c.c_double) for k in ("x", "y", "w", "h")]

    cg = c.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    cg.CGDisplayBounds.restype = Rect
    cg.CGDisplayCopyDisplayMode.restype = c.c_void_p
    cg.CGDisplayModeGetPixelWidth.argtypes = [c.c_void_p]
    cg.CGDisplayModeGetPixelWidth.restype = c.c_size_t
    ids = (c.c_uint32 * 32)()
    count = c.c_uint32()
    require(cg.CGGetActiveDisplayList(len(ids), ids, c.byref(count)) == 0, "Список экранов недоступен")
    display_id = next((i for i in ids[:count.value] if cg.CGDisplayIsBuiltin(i)), None)
    require(display_id is not None, "Встроенный экран не активен. Параметры экрана не изменены.")
    bounds = cg.CGDisplayBounds(display_id)
    mode = cg.CGDisplayCopyDisplayMode(display_id)
    require(mode, "Не удалось определить разрешение экрана")
    try:
        factor = 2 if cg.CGDisplayModeGetPixelWidth(mode) >= 1.5 * bounds.w else 1
    finally:
        cf = c.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
        cf.CFRelease.argtypes = [c.c_void_p]
        cf.CFRelease.restype = None
        cf.CFRelease(mode)
    points = [int(bounds.w), int(bounds.h)]
    require(all(0 < v * factor <= 8192 for v in points), "Недопустимый размер экрана")
    return {"origin": f"{int(bounds.x)},{int(bounds.y)}", "points": points,
            "surface": [v * factor for v in points], "percent": scale * factor,
            "render": [((v * scale * factor // 100) + 1) & ~1 for v in points]}


def signature(runtime, game):
    binary = runtime / "MacOS/xr_3da"
    data = binary.read_bytes()
    for marker in (b"Offscreen window invariant failed", b"XRFLIGHT1", b"full_fx_surge_day", b"rays,wfx,x,y,z"):
        require(marker in data, "Для теста требуется специальная сборка FlightBench")
    require((runtime / "Resources/cs/gamedata").is_dir(), "Не найдены ресурсы движка")
    for folder in ("levels", "resources"):
        require(any((game / folder).glob("*.db*")), "Не найдены архивы " + folder)
    inventory = [[p.parent.name, p.name, p.stat().st_size, p.stat().st_mtime_ns]
                 for name in ARCHIVES for p in sorted((game / name).glob("*.db*")) if p.is_file()]
    require(inventory, "Не найдены файлы классической Clear Sky")
    return {"engine_sha256": hashlib.sha256(data).hexdigest(),
            "archive_index_sha256": hashlib.sha256(json.dumps(inventory).encode()).hexdigest()}


def plan_text(level, shots, previews):
    require(re.fullmatch(r"[a-z0-9_]+", level) and 0 < len(shots) <= 256, "Неверный план пролёта")
    lines = [f"XRFLIGHT1 {level} {len(shots)}"]
    for shot in shots:
        weather = WEATHER[shot["weather"]]
        require(level in weather.get("only", [level]), "Этот профиль не предусмотрен для карты")
        hour, minute = map(int, weather["time"].split(":"))
        sec = 3600 * hour + 60 * minute
        coords = " ".join(str(x) for vector in shot["rail"] for x in vector)
        lines.append(f'{weather["preset"]} {sec} {shot["seconds"]} {shot["warmup"]} {int(previews)} {coords}')
    return "\n".join(lines) + "\n"


def command(binary, level, config):
    require(re.fullmatch(r"[a-z0-9_]+", level), "Некорректное имя карты")
    args = [str(binary), "-cs", "-nosplash", "-nointro", "-no_gamepad", "-i", "-silent_error_mode",
            "-force_flushlog", "-mac_bench", "-fsltx", "fsgame.ltx", "-mac_extreme",
            "-mac_grass", "-mac_shafts", "-mac_" + config["distance"], "-mac_nocounter",
            "-mac_flight"]
    if config["uncapped"]:
        args.append("-mac_uncapped")
    return args + ["-start", f"server({level}/single) client(localhost)"]


def workspace(cwd, game, runtime, plan):
    for name in ARCHIVES:
        if (game / name).is_dir():
            (cwd / name).symlink_to(game / name)
    (cwd / "gamedata").symlink_to(runtime / "Resources/cs/gamedata")
    shutil.copyfile(runtime / "Resources/fsgame.ltx", cwd / "fsgame.ltx")
    (cwd / "_appdata_").mkdir()
    (cwd / "_appdata_/user.ltx").write_text(PROFILE, encoding="ascii")
    (cwd / "flight.txt").write_text(plan, encoding="ascii")


def stop(child):
    if child.poll() is None:
        child.terminate()
        try:
            child.wait(timeout=3)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()


def load_probe(proc, records):
    """Only inspect aggregate CPU counters and this run's own child process."""
    watcher = None
    try:
        watcher = subprocess.Popen(["/usr/sbin/iostat", "-w", "1"], stdout=subprocess.PIPE,
                                   stderr=subprocess.DEVNULL, text=True)
        first = True
        for line in watcher.stdout:
            if proc.poll() is not None:
                break
            cols = line.split()
            if len(cols) < 7 or not cols[0][0].isdigit():
                continue
            if first:  # cumulative since boot
                first = False
                continue
            stamp = time.time() * 1000
            mark = subprocess.run(["/bin/ps", "-p", str(proc.pid), "-o", "pcpu="], text=True,
                                  stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=3)
            if mark.stdout.strip():
                records.append((stamp, 100 - int(cols[-4]), float(mark.stdout)))
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass  # Missing CPU information is reported separately from frame timing.
    finally:
        if watcher:
            stop(watcher)
            watcher.stdout.close()


def invoke(args, env, cwd, log, timeout):
    records = []
    with log.open("xb") as handle:
        proc = subprocess.Popen(args, cwd=cwd, env=env, stdout=handle, stderr=subprocess.STDOUT,
                                stdin=subprocess.DEVNULL, start_new_session=True)
        probe = threading.Thread(target=load_probe, args=(proc, records), daemon=True)
        try:
            probe.start()
            status = proc.wait(timeout=timeout)
        finally:
            stop(proc)
            if probe.ident is not None:
                probe.join(timeout=6)
    require(status != 70, "Движок прервал тест из-за нарушения фонового режима")
    require(status == 0, f"Движок завершился с кодом {status}")
    return records


def run_one(runtime, game, level, shots, config, out):
    """Use an empty staging directory. The caller commits it only after validation."""
    display = screen(config["scale"])
    require(display["surface"] == config["surface"] and display["render"] == config["render"],
            "Во время тестов изменилось разрешение встроенного экрана")
    surface = "x".join(map(str, display["surface"]))
    render = "x".join(map(str, display["render"]))
    plan = plan_text(level, shots, config["previews"])
    (out / "flight.txt").write_text(plan, encoding="ascii")
    args = command(runtime / "MacOS/xr_3da", level, config)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("OPENXRAY_", "SDL_", "ALSOFT_"))}
    env.update(SDL_MAC_BACKGROUND_APP="1", ALSOFT_DRIVERS="null", OPENXRAY_BENCH_SURFACE=surface,
               OPENXRAY_DISPLAY_ORIGIN=display["origin"], OPENXRAY_RENDER_PERCENT=str(display["percent"]))
    timeout = 110 + sum((s["seconds"] + s["warmup"] + 1) * 1.6 for s in shots)
    with tempfile.TemporaryDirectory(prefix="oxr-flight-", dir="/tmp") as tmp:
        cwd = Path(tmp)
        workspace(cwd, game, runtime, plan)
        log = out / "engine.log"
        samples = invoke(args, env, cwd, log, timeout)
        text = log.read_bytes().decode("utf8", errors="replace")
        lines = [line for line in text.splitlines() if line.startswith(("* Mac ", "* Flight origin ",
                                                                         "* GPU vendor:", "* GPU OpenGL version:"))]
        # Keep only the renderer, profile and measurements. No local paths in successful reports.
        log.write_text("\n".join(lines) + "\n", encoding="utf8")
        for expected in (f"* Mac flight loaded {level}, {len(shots)} shots",
                         f"* Mac offscreen surface {surface}", f"* Mac render resolution {render}",
                         f"* Mac benchmark finished. {render} offscreen, hidden 1, focus 0, grabbed 0"):
            require(expected in lines, "Нет подтверждения режима замера " + expected)
        anchor = float(next(s.split()[-1] for s in lines if s.startswith("* Flight origin ")))
        with (out / "load.csv").open("x", newline="", encoding="ascii") as stream:
            writer = csv.writer(stream)
            writer.writerow(["clock_ms", "cpu", "game_cpu"])
            for stamp, cpu, game_cpu in samples:
                writer.writerow([round(stamp - anchor, 2), cpu, game_cpu])
        shutil.copyfile(cwd / "flight.csv", out / "frames.csv")
        if config["previews"]:
            for i in range(len(shots)):
                name = f"shot-{i:03d}.jpg"
                shutil.copyfile(cwd / "_appdata_/screenshots" / name, out / name)
    result = trial(out, shots, config["previews"])
    result["origin"] = anchor
    result["level"] = level
    return result
