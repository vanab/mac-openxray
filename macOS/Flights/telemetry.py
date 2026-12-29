"""Read native Clear Sky flight samples. No third-party modules are needed."""
import csv
import json
import math
import statistics
from collections import defaultdict
from pathlib import Path

COLUMNS = ("shot,clock_ms,frame,update,render,progress,polys,draws,static_verts,tree_verts,"
           "sector,shafts,rain,far,fog,lightning,wet,rays,wfx,x,y,z").split(",")
ROOT = Path(__file__).resolve().parent
WEATHER = {entry["id"]: entry for entry in json.loads((ROOT / "weather.json").read_text(encoding="utf8"))}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def at(rail, t):
    a, b, c = rail[:3]
    return [(1 - t)**2 * x + 2 * t * (1 - t) * y + t**2 * z for x, y, z in zip(a, b, c)]


def path_length(rail):
    path = [at(rail, i / 100) for i in range(101)]
    return round(sum(math.dist(a, b) for a, b in zip(path, path[1:])), 1)


def read_frames(path):
    data = defaultdict(list)
    last = -1
    with Path(path).open(encoding="ascii", newline="") as stream:
        reader = csv.DictReader(stream)
        require(reader.fieldnames == COLUMNS, "Неожиданные поля в файле кадров")
        for row in reader:
            sample = {k: float(v) for k, v in row.items()}
            require(all(map(math.isfinite, sample.values())), "Некорректное число в файле кадров")
            i = int(row["shot"])
            require(sample["clock_ms"] > last and sample["frame"] > 0, "Время кадра должно возрастать")
            if data[i]:
                require(abs(sample["clock_ms"] - last - sample["frame"]) < .002,
                        "Обнаружен пропуск в хронологии кадров")
            last = sample["clock_ms"]
            data[i].append(sample)
    return data


def validate(rows, shot):
    """Reject a missing world, unmoving/wrong camera or unexpected weather."""
    mode = WEATHER[shot["weather"]]
    duration = shot["seconds"] * 1000
    prefix = f'{shot["weather"]} / {shot["route"]}'
    require(len(rows) >= 4, prefix + " — мало кадров")
    elapsed = sum(row["frame"] for row in rows)
    require(duration - 3 <= elapsed <= duration + max(row["frame"] for row in rows) * 2 + 3,
            prefix + " — длительность вне ожидаемых границ")
    require(rows[0]["progress"] == 0 and rows[-1]["progress"] >= .6, prefix + " — неполный маршрут")
    previous = -1
    for row in rows:
        t = row["progress"]
        require(previous <= t <= 1, prefix + " — скачок траектории")
        previous = t
        require(math.dist(at(shot["rail"], t), [row[k] for k in "xyz"]) < .02,
                prefix + " — фактическая позиция камеры отличается от плана")
        require(0 <= row["sector"] < 65535 and row["static_verts"] > 0 and row["polys"] > 0,
                prefix + " — отсутствует геометрия уровня")
        require(abs(row["rain"] - mode["rain"]) < .003 and abs(row["shafts"] - mode["shafts"]) < .003,
                prefix + " — интенсивность дождя или лучей отличается от заданной")
        require(bool(row["wfx"]) == mode.get("wfx", False), prefix + " — неверное состояние эффекта выброса")
    if mode["shafts"]:
        require(any(r["rays"] for r in rows), prefix + " — объёмный свет не отрисован")
    if mode["rain"]:
        require(any(r["wet"] for r in rows), prefix + " — проход мокрых поверхностей отсутствует")


def read_load(path):
    with Path(path).open(newline="", encoding="ascii") as f:
        return [{k: float(v) for k, v in row.items()} for row in csv.DictReader(f)]


def load_during(rows, samples):
    """iostat samples describe the preceding interval, about one second long."""
    start, stop = rows[0]["clock_ms"] - rows[0]["frame"], rows[-1]["clock_ms"]
    return [s for s in samples if start <= s["clock_ms"] - 500 < stop]


def cpu_flag(metrics):
    """Select repeats by system load or sample coverage, independently of FPS."""
    if (metrics["cpu_n"] < metrics["seconds"] * .75 or
            metrics["cpu"] is None or metrics["cpu_busy_pct"] is None):
        return "short_sample"
    if metrics["cpu_busy_pct"] >= 25:
        return "saturation"
    if metrics["cpu"] >= 75:
        return "high_cpu"
    return ""


def retry_plan(initial, shots):
    """Keep the original order and camera, and warm up the first repeat."""
    require(len(initial["shots"]) == len(shots), "Неверное количество исходных пролётов")
    pairs = []
    for index, (before, shot) in enumerate(zip(initial["shots"], shots)):
        require(before["index"] == index and all(before[k] == v for k, v in shot.items()),
                "Исходный пролёт отличается от плана")
        if cpu_flag(before["stats"]):
            warmup = shot["warmup"] if pairs else max(4., shot["warmup"])
            pairs.append((before, dict(shot, warmup=warmup)))
    return pairs


def quantile(sorted_values, percent):
    return sorted_values[math.ceil(percent * len(sorted_values) / 100) - 1]


def stats(rows, samples=()):
    """All aggregate quantiles and rates are computed from original frames."""
    def mean(key, values=rows):
        return sum(r[key] for r in values) / len(values)

    times = sorted(r["frame"] for r in rows)
    count = len(times)
    total_ms = sum(times)
    tail = max(1, math.ceil(count / 100))
    p99 = quantile(times, 99)
    fps = count * 1000 / total_ms
    slow = sum(t > 20 for t in times)
    return {
        "frames": count, "seconds": round(total_ms / 1000, 4),
        "fps": round(fps, 3), "low1": round(1000 * tail / sum(times[-tail:]), 3),
        "p50": round(statistics.median(times), 3), "p95": round(quantile(times, 95), 3),
        "p99": round(p99, 3), "max": round(times[-1], 3),
        "slow": slow, "slow_pct": round(100 * slow / count, 3),
        "over33": sum(t > 1000 / 30 for t in times), "over50": sum(t > 50 for t in times),
        "target": fps >= 59.5 and p99 <= 20,
        "cpu": round(mean("cpu", samples), 1) if samples else None,
        "game_cpu": round(mean("game_cpu", samples), 1) if samples else None,
        "cpu_busy_pct": round(100 * sum(s["cpu"] >= 90 for s in samples) / len(samples), 2) if samples else None,
        "cpu_n": len(samples), "polys": round(mean("polys")), "draws": round(mean("draws")),
        "static": round(mean("static_verts")), "trees": round(mean("tree_verts")),
        "lightning": int(sum(r["lightning"] for r in rows)),
        "wet_pct": round(100 * mean("wet"), 2), "rays_pct": round(100 * mean("rays"), 2),
        "shafts": round(mean("shafts"), 3), "rain": round(mean("rain"), 3),
        "far": round(mean("far"), 1), "fog": round(mean("fog"), 1), "wfx": bool(rows[0]["wfx"])
    }


def trace(rows, n=40):
    """Time bins for the local plot, retaining both medians and the worst frame."""
    bins = [[] for _ in range(n)]
    for r in rows:
        bins[min(n-1, int(r["progress"] * n))].append(r["frame"])
    return [[round(statistics.median(b), 2), round(max(b), 2)] if b else None for b in bins]


def trial(directory, shots, with_previews=True):
    directory = Path(directory)
    samples = read_load(directory / "load.csv")
    frames = read_frames(directory / "frames.csv")
    require(set(frames) == set(range(len(shots))), "Список полётов не соответствует плану")
    groups = defaultdict(list)
    loads = defaultdict(list)
    items = []
    for i, shot in enumerate(shots):
        rows = frames[i]
        validate(rows, shot)
        weather = shot["weather"]
        groups[weather].extend(rows)
        subset = load_during(rows, samples)
        loads[weather].extend(subset)
        entry = dict(shot, index=i, stats=stats(rows, subset), trace=trace(rows))
        if with_previews:
            name = f"shot-{i:03d}.jpg"
            jpg = (directory / name).read_bytes()
            require(jpg.startswith(b"\xff\xd8") and jpg.endswith(b"\xff\xd9"), "Повреждён снимок пролёта")
            entry["image"] = name
        items.append(entry)
    cells = {w: stats(rows, loads[w]) for w, rows in groups.items()}
    return {"shots": items, "cells": cells,
            "summary": stats([row for rows in groups.values() for row in rows],
                             [s for samples in loads.values() for s in samples])}
