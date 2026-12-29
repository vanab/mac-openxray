"""Build a local, portable report. It never needs a server or external assets."""
import csv
from collections import defaultdict
import io
import json
import os
import re
import statistics
import tempfile
from pathlib import Path

from telemetry import ROOT, cpu_flag, path_length, quantile, require, retry_plan, trial
from engine import plan_text


def write(path, text):
    with tempfile.NamedTemporaryFile("w", encoding="utf8", dir=path.parent, newline="", delete=False) as f:
        f.write(text)
    os.replace(f.name, path)


def csv_file(path, rows):
    buf = io.StringIO()
    writer = csv.DictWriter(buf, fieldnames=list(rows[0]))
    writer.writeheader()
    writer.writerows(rows)
    write(path, "\ufeff" + buf.getvalue())


def combined(items):
    # The underlying durations of whole shots are stored at 0.1 ms resolution.
    total = sum(s["seconds"] for s in items)
    frames = sum(s["frames"] for s in items)
    return {
        "frames": frames, "seconds": round(total, 4), "fps": round(frames / total, 3),
        "cases": len(items), "target": sum(s["target"] for s in items),
        "slow": sum(s["slow"] for s in items), "over50": sum(s["over50"] for s in items),
        "busy": sum((s["cpu_busy_pct"] or 0) >= 25 for s in items)
    }


def frame_profiles(directory):
    # The 40-bin chart is compact. Recover the exact pose of the slowest
    # individual frame from the source trace for the crosshair on the path.
    peaks = {}
    measures = defaultdict(lambda: {"update": [], "render": []})
    profiles = {}
    with (directory / "frames.csv").open("r", encoding="ascii", newline="") as stream:
        reader = csv.reader(stream)
        cols = {k: i for i, k in enumerate(next(reader))}
        for row in reader:
            number = int(row[cols["shot"]])
            interval = float(row[cols["frame"]])
            for key, values in measures[number].items():
                values.append(float(row[cols[key]]))
            if number not in peaks or interval > peaks[number]["frame"]:
                peaks[number] = {k: float(row[cols[k]]) for k in ("frame", "progress", "x", "y", "z", "update", "render")}
    for number, observations in measures.items():
        profile = {}
        for key, values in observations.items():
            values.sort()
            profile[key + "_median"] = round(statistics.median(values), 4)
            profile[key + "_p99"] = round(quantile(values, 99), 4)
            profile[key + "_over20"] = sum(x > 20 for x in values)
        profiles[number] = profile
    return peaks, profiles


def read_result(directory, level, shots, previews, verify=True):
    result = json.loads((directory / "result.json").read_text(encoding="utf8"))
    require(result["level"] == level and len(result["shots"]) == len(shots), "Повреждена сводка уровня")
    if verify:
        require((directory / "flight.txt").read_text(encoding="ascii") == plan_text(level, shots, previews),
                "План изменён")
        restored = trial(directory, shots, previews)
        require(all(restored[k] == result[k] for k in restored), "Расхождение с исходными кадрами " + level)
        log = (directory / "engine.log").read_text(encoding="utf8")
        require("hidden 1, focus 0, grabbed 0" in log, "Нет подтверждения скрытого режима")
    return result


def retry_rows(level, pairs, result):
    """Derive both sides from the runs. Exported CSVs are never an input."""
    require(len(pairs) == len(result["shots"]), "Неполная повторная серия")
    for (original, shot), other in zip(pairs, result["shots"]):
        require(all(other[k] == v for k, v in shot.items()), "Повтор отличается от запланированного пролёта")
        before, after = original["stats"], other["stats"]
        row = {"map": level, "weather": original["weather"], "route": original["route"],
               "reason": cpu_flag(before), "before_shot": original["index"], "repeat_shot": other["index"]}
        for key in ("cpu", "fps", "p99", "low1", "frames", "seconds"):
            row["before_" + key], row["repeat_" + key] = before[key], after[key]
        row["repeat_note"] = cpu_flag(after)
        yield row


def report_data(output, verify):
    manifest = json.loads((output / "manifest.json").read_text(encoding="utf8"))
    require(manifest["format"] == 1, "Неизвестная версия отчёта")
    maps = {m["id"]: m for m in manifest["maps"]}
    modes = {w["id"]: w for w in manifest["conditions"]}
    report = {key: manifest[key] for key in ("profile", "host", "identity", "conditions")}
    report["maps"] = []
    report["planned"] = len(maps)
    report["survey"] = (output / "survey.csv").is_file()
    report["diagnostics"] = (output / "diagnostics/index.html").is_file()
    report["presentation"] = (output / "fullscreen.csv").is_file() and (output / "fullscreen.log").is_file()
    report["rechecks"] = []
    report["rows"] = []
    report["details"] = []
    common = [w for w, mode in modes.items() if not mode.get("only")]
    for lv, shots in manifest["plan"].items():
        require(re.fullmatch("[a-z0-9_]+", lv), "Неверное имя уровня")
        directory = output / "runs" / lv
        if not (directory / "result.json").is_file():
            continue
        result = read_result(directory, lv, shots, manifest["profile"]["previews"], verify)
        repeat = output / "repeat" / lv
        if (repeat / "result.json").is_file():
            pairs = retry_plan(result, shots)
            measured = read_result(repeat, lv, [s for _, s in pairs], False, verify)
            report["rechecks"].extend(retry_rows(lv, pairs, measured))
        peaks, profiles = frame_profiles(directory)
        m = maps[lv]
        notes = {e["id"]: e for e in m["routes"]}
        for route in m["routes"]:
            route["length"] = path_length(route["rail"])
        m["cells"] = result["cells"]
        m["shots"] = []
        m["origin"] = result["origin"]
        for w, stats in m["cells"].items():
            report["rows"].append({"map": lv, "title": m["title"],
                                   "weather": w, "name": modes[w]["title"], "time": modes[w]["time"],
                                   "preset": modes[w]["preset"], "special": w not in common, **stats})
        for s in result["shots"]:
            r = notes[s["route"]]
            item = {k: v for k, v in s.items() if k != "rail"}
            item["peak"] = peaks[s["index"]]
            item["stages"] = profiles[s["index"]]
            movie = f'films/{lv}-{s["route"]}-{s["weather"]}.mp4'
            if (output / movie).is_file():
                item["movie"] = movie
            m["shots"].append(item)
            report["details"].append({"map": lv, "title": m["title"], "weather": s["weather"],
                                      "time": modes[s["weather"]]["time"], "route": r["id"],
                                      "location": r["name"], "meters": r["length"], "shot": s["index"],
                                      "warmup": s["warmup"], **s["stats"], **item["stages"]})
        report["maps"].append(m)
    require(report["maps"], "Не найдено ни одной завершённой карты")
    report["summary"] = combined(report["rows"])
    report["summary"]["movies"] = sum("movie" in s for m in report["maps"] for s in m["shots"])
    report["summary"]["flights"] = len(report["details"])
    report["shared"] = combined([r for r in report["rows"] if not r["special"]]) if common else None
    report["weather"] = []
    for w in modes:
        rows = [r for r in report["rows"] if r["weather"] == w]
        if rows:
            report["weather"].append({"id": w, "title": modes[w]["title"], **combined(rows)})
    return report


def generate(output, verify=False, quiet=False):
    output = Path(output)
    report = report_data(output, verify)
    csv_file(output / "summary.csv", report.pop("rows"))
    csv_file(output / "routes.csv", report.pop("details"))
    csv_file(output / "weather.csv", report["weather"])
    if report["rechecks"]:
        csv_file(output / "repeat.csv", report["rechecks"])
    source = json.dumps(report, ensure_ascii=False, allow_nan=False, separators=(",", ":")).replace("<", "\\u003c")
    write(output / "metrics.json", source + "\n")
    page = (ROOT / "viewer.html").read_text(encoding="utf8")
    page = page.replace("/* CSS */", (ROOT / "report.css").read_text(encoding="utf8"))
    page = page.replace("/* JAVASCRIPT */", (ROOT / "report.js").read_text(encoding="utf8"))
    write(output / "index.html", page.replace("<!-- JSON -->", source))
    if not quiet:
        print(f'Проверено карт {len(report["maps"])}/{report["planned"]} · '
              f'сценариев {report["summary"]["cases"]} · кадров {report["summary"]["frames"]}', flush=True)
        print(output / "index.html", flush=True)
