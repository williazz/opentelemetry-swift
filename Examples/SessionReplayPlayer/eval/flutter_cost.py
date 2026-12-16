#!/usr/bin/env python3
"""Measures what Flutter capture costs a run: UI-isolate walk time, frame build and raster times, and
main-thread time and bytes as the replay records report them.

    python eval/flutter_cost.py <run_dir>

Reads <run_dir>/logs.jsonl: `eval.flutter.frames` records, which the otel_eval_telemetry plugin (or
an app's own eval channel) emits every 5 s from Flutter's FrameTiming and SessionReplay.stats, and
the `session.replay.*` records' cumulative `st` counters. Writes eval/flutter-cost.json with:

- dart_walks, dart_walk_ms_mean, dart_walk_ms_max: walks of the Flutter tree, encoding included.
- dart_walk_share: their UI-isolate time over the windows' wall time. The UI isolate runs on the
  iOS main thread since Flutter 3.29.
- build_p90_ms, raster_p90_ms: medians over 5 s windows of each window's p90 frame build and raster
  time; slow_build_share, slow_raster_share: frames whose build or raster took over 16.7 ms.
- main_thread_share: the replay's main-thread time (st[1]: native walks plus Dart walks and native
  decoding) over the session's record span; replay_kb_per_min: replay record bodies per minute.
"""
import argparse
import json
import statistics
from pathlib import Path


def records(logs: Path):
    for line in logs.open():
        for resource in json.loads(line).get("resourceLogs", []):
            for scope in resource.get("scopeLogs", []):
                yield from scope.get("logRecords", [])


def value(attribute: dict):
    v = attribute["value"]
    if "intValue" in v:
        return int(v["intValue"])
    if "arrayValue" in v:
        return [int(x.get("intValue", 0)) for x in v["arrayValue"].get("values", [])]
    return next(iter(v.values()))


def measure(run_dir: Path) -> dict:
    windows, bodies = [], []
    for record in records(run_dir / "logs.jsonl"):
        name = record.get("eventName") or ""
        if name == "eval.flutter.frames":
            windows.append({a["key"].removeprefix("eval."): value(a) for a in record.get("attributes", [])})
        elif name.startswith("session.replay.") and "stringValue" in record.get("body", {}):
            text = record["body"]["stringValue"]
            body = json.loads(text)
            bodies.append((body.get("ts"), len(text.encode()), body.get("st")))
    windows.sort(key=lambda w: w["start_ms"])
    result: dict = {"windows": len(windows)}
    if windows:
        wall_s = sum(w["end_ms"] - w["start_ms"] for w in windows) / 1000
        frames = sum(w["frames"] for w in windows) or 1
        last = windows[-1]
        walks = last.get("walks", 0)
        result |= {
            "dart_walks": walks,
            "dart_walk_ms_mean": round(last.get("walk_us", 0) / walks / 1000, 3) if walks else None,
            "dart_walk_ms_max": round(last.get("walk_slowest_us", 0) / 1000, 3),
            "dart_walk_share": round(last.get("walk_us", 0) / 1e6 / wall_s, 5) if wall_s else None,
            "build_p90_ms": round(statistics.median(w["build_us"][2] for w in windows) / 1000, 3),
            "raster_p90_ms": round(statistics.median(w["raster_us"][2] for w in windows) / 1000, 3),
            "slow_build_share": round(sum(w["build_us"][4] for w in windows) / frames, 5),
            "slow_raster_share": round(sum(w["raster_us"][4] for w in windows) / frames, 5),
            "frames_per_s": round(frames / wall_s, 2) if wall_s else None,
        }
    bodies = [b for b in bodies if b[0] is not None]
    if len(bodies) >= 2:
        bodies.sort()
        span_s = (bodies[-1][0] - bodies[0][0]) / 1000
        stats = [b[2] for b in bodies if b[2]]
        if span_s > 0:
            result["main_thread_share"] = round(stats[-1][1] / 1e6 / span_s, 5) if stats else None
            result["replay_kb_per_min"] = round(sum(b[1] for b in bodies) / 1024 / (span_s / 60), 2)
    return result


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("run_dir", type=Path)
    a = p.parse_args()
    result = measure(a.run_dir)
    out = a.run_dir / "eval"
    out.mkdir(exist_ok=True)
    (out / "flutter-cost.json").write_text(json.dumps(result, indent=1))
    print(json.dumps(result))


if __name__ == "__main__":
    main()
