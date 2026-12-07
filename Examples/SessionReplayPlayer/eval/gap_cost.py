#!/usr/bin/env python3
"""Measures the device cost the gap experiment adds to score_run.py's: walk tail, wire in motion, memory.

    python eval/gap_cost.py <run_dir>

Body bytes by motion need eval/motion-step.csv from motion_score.py, whose motion flags mark when
the recording moved; without it (replay off) they are left out. Writes eval/gap-cost.json with:

- walk_ms_interval_p99: p99 over consecutive replay records of (walk µs added) / (walks added), the
  mean walk time in each interval. Records carry cumulative walk counters (`st`), not single walks,
  so this is the closest tail the wire allows, and it is at most the true p99 walk.
- walk_ms_max and slow_walk_records: the longest single walk, and the number of records whose
  interval held a walk over one 60 Hz frame (16.7 ms), from the third `st` counter, the longest walk
  since the previous record. None when the SDK predates that counter.
- deferred_ms_max: the longest main-thread turn the SDK ran outside a walk, from the fourth `st`
  counter. None when the SDK predates it; such an SDK runs no deferred turns.
- turn_ms_max and slow_turn_records: the same as walk_ms_max and slow_walk_records over every
  main-thread turn replay ran, walks and deferred turns alike.
- walk_gap_ms_max and stall_gaps: the longest time between two consecutive walks, and the number of
  such gaps over 2.25 s, the 2 s longest interval plus timer slack. Only gaps between records of
  consecutive walks are visible, since walks that find no change send no record.
- body_kb_per_min_motion and body_kb_per_min_still: replay record body bytes per minute of motion
  or still time, by the motion flag of the 30 fps sample nearest each record's `ts`.
- rss_mb_p50: the app's resident memory from Revyl's perf stream.
"""
import argparse
import bisect
import csv
import json
from pathlib import Path

FRAME_MS = 1000 / 60
STALL_MS = 2250


def replay_bodies(logs: Path) -> list[dict]:
    bodies = []
    for line in logs.open():
        for resource in json.loads(line).get("resourceLogs", []):
            for scope in resource.get("scopeLogs", []):
                for record in scope.get("logRecords", []):
                    name = record.get("eventName") or ""
                    text = record.get("body", {}).get("stringValue")
                    if name.startswith("session.replay.") and text:
                        body = json.loads(text)
                        bodies.append({"name": name, "bytes": len(text.encode()), "ts": body.get("ts"), "st": body.get("st")})
    return bodies


def percentile(values: list[float], q: float) -> float | None:
    if not values:
        return None
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, int(q * len(ordered)))]


def measure(run_dir: Path) -> dict:
    bodies = replay_bodies(run_dir / "logs.jsonl")
    counters = sorted((b["ts"], b["st"]) for b in bodies if b["st"] and b["ts"])
    interval_ms = [(c1[1] - c0[1]) / 1000 / (c1[0] - c0[0]) for (_, c0), (_, c1) in zip(counters, counters[1:]) if c1[0] > c0[0]]
    slowest_ms = [st[2] / 1000 for _, st in counters if len(st) > 2]
    deferred_ms = [st[3] / 1000 for _, st in counters if len(st) > 3]
    turn_ms = [max(st[2:4]) / 1000 for _, st in counters if len(st) > 2]
    walk_gaps_ms = [t1 - t0 for (t0, c0), (t1, c1) in zip(counters, counters[1:]) if c1[0] - c0[0] == 1]

    motion_csv = run_dir / "eval" / "motion-step.csv"
    samples = list(csv.DictReader(motion_csv.open())) if motion_csv.exists() else []
    times = [float(s["app_ms"]) for s in samples]
    flags = [s["motion"] == "1" for s in samples]
    fps_interval_s = (times[-1] - times[0]) / 1000 / max(1, len(times) - 1) if times else 0
    motion_minutes = sum(flags) * fps_interval_s / 60
    still_minutes = (len(flags) - sum(flags)) * fps_interval_s / 60
    motion_bytes = still_bytes = 0
    for body in bodies:
        if body["ts"] is None or not times or body["ts"] < times[0] or body["ts"] > times[-1]:
            continue
        i = bisect.bisect_left(times, body["ts"])
        if i == len(times) or (i > 0 and body["ts"] - times[i - 1] <= times[i] - body["ts"]):
            i -= 1
        if flags[i]:
            motion_bytes += body["bytes"]
        else:
            still_bytes += body["bytes"]

    rss = []
    perf = run_dir / "perf.jsonl"
    if perf.exists():
        for line in perf.open():
            for item in json.loads(line).get("items", []):
                kb = (item.get("memory_app") or {}).get("rss_kb")
                if kb:
                    rss.append(kb / 1024)
    run = json.loads((run_dir / "run.json").read_text())
    return {
        "run_id": run.get("run_id"), "arm": run.get("arm"),
        "walk_ms_interval_p50": round(percentile(interval_ms, 0.5), 3) if interval_ms else None,
        "walk_ms_interval_p99": round(percentile(interval_ms, 0.99), 3) if interval_ms else None,
        "walk_ms_max": round(max(slowest_ms), 3) if slowest_ms else None,
        "slow_walk_records": sum(ms > FRAME_MS for ms in slowest_ms) if slowest_ms else None,
        "deferred_ms_max": round(max(deferred_ms), 3) if deferred_ms else None,
        "turn_ms_max": round(max(turn_ms), 3) if turn_ms else None,
        "slow_turn_records": sum(ms > FRAME_MS for ms in turn_ms) if turn_ms else None,
        "walk_gap_ms_max": max(walk_gaps_ms) if walk_gaps_ms else None,
        "stall_gaps": sum(ms > STALL_MS for ms in walk_gaps_ms) if walk_gaps_ms else None,
        "body_kb_per_min_motion": round(motion_bytes / 1024 / motion_minutes, 1) if motion_minutes else None,
        "body_kb_per_min_still": round(still_bytes / 1024 / still_minutes, 1) if still_minutes else None,
        "rss_mb_p50": round(percentile(rss, 0.5), 1) if rss else None,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("run_dir", type=Path)
    run_dir = parser.parse_args().run_dir
    result = measure(run_dir)
    (run_dir / "eval" / "gap-cost.json").write_text(json.dumps(result, indent=1) + "\n")
    print(json.dumps(result))


if __name__ == "__main__":
    main()
