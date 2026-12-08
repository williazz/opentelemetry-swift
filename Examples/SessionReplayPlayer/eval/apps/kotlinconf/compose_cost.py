#!/usr/bin/env python3
"""Measures what Compose capture costs a run: Kotlin walk time, the replay's main-thread time and
bytes, and the display-link frames the replay trace counted and dropped.

    python eval/apps/kotlinconf/compose_cost.py <run_dir>

Reads <run_dir>/logs.jsonl: `eval.compose.walks` records, which the KotlinConf eval app's
ReplayTelemetry emits every 5 s with cumulative totals of the walks Kotlin posted to the
SessionReplayCompose bridge; the `session.replay.*` records' cumulative `st` counters; and, with
SESSION_REPLAY_TRACE=on, the `session.replay.trace` records' cumulative `fr` and `dr` counters.
Writes eval/compose-cost.json with:

- kotlin_walks, kotlin_walk_ms_mean, kotlin_walk_ms_max: walks of the Compose layout tree,
  encoding and image drawing included.
- kotlin_walk_share: their main-thread time over the wall time from the first walk to the last
  window's end. Compose runs on the iOS main thread.
- main_thread_share: the replay's main-thread time (st[1]: native walks plus Kotlin walks and
  native decoding) over the session's record span; replay_kb_per_min: replay record bodies per
  minute.
- trace_frames, trace_dropped, dropped_share: display-link frames and the frames missed between
  them, from the last trace record.
"""
import argparse
import json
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
    return next(iter(v.values()))


def measure(run_dir: Path) -> dict:
    windows, bodies, traces = [], [], []
    for record in records(run_dir / "logs.jsonl"):
        name = record.get("eventName") or ""
        body = record.get("body", {})
        if name == "eval.compose.walks":
            windows.append({a["key"].removeprefix("eval."): value(a) for a in record.get("attributes", [])})
        elif name == "session.replay.trace" and "stringValue" in body:
            traces.append(json.loads(body["stringValue"]))
        elif name.startswith("session.replay.") and "stringValue" in body:
            text = body["stringValue"]
            parsed = json.loads(text)
            bodies.append((parsed.get("ts"), len(text.encode()), parsed.get("st")))
    result: dict = {"windows": len(windows)}
    if windows:
        last = max(windows, key=lambda w: w["end_ms"])
        wall_s = (last["end_ms"] - last["start_ms"]) / 1000
        walks = last["walks"]
        result |= {
            "kotlin_walks": walks,
            "kotlin_walk_ms_mean": round(last["walk_us"] / walks / 1000, 3) if walks else None,
            "kotlin_walk_ms_max": round(last["walk_slowest_us"] / 1000, 3),
            "kotlin_walk_share": round(last["walk_us"] / 1e6 / wall_s, 5) if wall_s > 0 else None,
        }
    bodies = [b for b in bodies if b[0] is not None]
    if len(bodies) >= 2:
        bodies.sort(key=lambda b: b[0])
        span_s = (bodies[-1][0] - bodies[0][0]) / 1000
        stats = [b[2] for b in bodies if b[2]]
        if span_s > 0:
            result["main_thread_share"] = round(stats[-1][1] / 1e6 / span_s, 5) if stats else None
            result["replay_kb_per_min"] = round(sum(b[1] for b in bodies) / 1024 / (span_s / 60), 2)
    if traces:
        last = max(traces, key=lambda t: t.get("w", 0))
        frames, dropped = last.get("fr", 0), last.get("dr", 0)
        result |= {"trace_frames": frames, "trace_dropped": dropped,
                   "dropped_share": round(dropped / (frames + dropped), 5) if frames + dropped else None}
    return result


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("run_dir", type=Path)
    a = p.parse_args()
    result = measure(a.run_dir)
    out = a.run_dir / "eval"
    out.mkdir(exist_ok=True)
    (out / "compose-cost.json").write_text(json.dumps(result, indent=1))
    print(json.dumps(result))


if __name__ == "__main__":
    main()
