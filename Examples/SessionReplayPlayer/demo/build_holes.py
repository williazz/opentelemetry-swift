"""Builds the before/after data for the capture-hole fix: per app, one `before` and one `after` run,
each with its Revyl recording, replay logs and the walks its scheduler trace recorded.

    python demo/build_holes.py --pair wikipedia=<runs dir>/wku04,<runs dir>/wku18 ... --out <site dir> [--label ...]

Each run directory needs logs.jsonl with session.replay.trace records (SESSION_REPLAY_TRACE=on),
run.json, eval/summary.json, revyl/timeline.json and recording.mp4. A walk's time is its trace
record's wall clock less the walk's duration. A walk gap is the time between consecutive walk
starts with the app active; an SDK hole is one of at least 1 s after taking away the firing tick's
lateness beyond 15 % of its delay, as eval/trace_holes.py counts it. Writes data/holes.json and
data/holes/<app>/{before,after}.jsonl, linking each recording.
"""
import argparse
import json
import os
from typing import Any

from build_h2h import link, taps

TRACE_EVENT = "session.replay.trace"
HOLE_MS = 1000.0
TIMER_LEEWAY = 0.15


def split_logs(path: str) -> tuple[str, list[dict[str, Any]]]:
    """The OTLP requests without trace records, as JSON lines, and the trace bodies in walk order."""
    lines, walks = [], []
    for line in open(path):
        request = json.loads(line)
        for resource in request.get("resourceLogs", []):
            for scope in resource.get("scopeLogs", []):
                kept = []
                for record in scope.get("logRecords", []):
                    if record.get("eventName") == TRACE_EVENT:
                        walks.append(json.loads(record["body"]["stringValue"]))
                    else:
                        kept.append(record)
                scope["logRecords"] = kept
        lines.append(json.dumps(request, separators=(",", ":")))
    return "\n".join(lines) + "\n", sorted(walks, key=lambda w: w["w"])


def sdk_gaps(walks: list[dict[str, Any]]) -> list[dict[str, float]]:
    """Every walk gap with the app active, with its SDK part."""
    gaps = []
    for a, b in zip(walks, walks[1:]):
        kinds = {event[1] for event in b["ev"]}
        if a["app"] != "active" or b["app"] != "active" or "start" in kinds or "stop" in kinds:
            continue
        fires = [event for event in b["ev"] if event[1] == "fire"]
        late = delay = 0.0
        if fires:
            late, token = fires[-1][2], fires[-1][3]
            delay = next((e[2] for e in reversed(b["ev"]) if e[1] == "sched" and e[3] == token), 0.0)
        sdk = b["t"] - a["t"] - max(0.0, late - TIMER_LEEWAY * delay)
        gaps.append({"startMs": round(a["wall"] - a["ms"]), "endMs": round(b["wall"] - b["ms"]), "sdkMs": round(sdk)})
    return gaps


def build_run(app: str, arm: str, run_dir: str, out: str, label: str) -> dict[str, Any]:
    target = os.path.join(out, "data", "holes", app)
    os.makedirs(target, exist_ok=True)
    logs, walks = split_logs(os.path.join(run_dir, "logs.jsonl"))
    with open(os.path.join(target, f"{arm}.jsonl"), "w") as f:
        f.write(logs)
    link(os.path.realpath(os.path.join(run_dir, "recording.mp4")), os.path.join(target, f"{arm}.mp4"))
    run = json.load(open(os.path.join(run_dir, "run.json")))
    summary = json.load(open(os.path.join(run_dir, "eval", "summary.json")))
    gaps = sdk_gaps(walks)
    holes = [g for g in gaps if g["sdkMs"] >= HOLE_MS]
    return {"id": os.path.basename(run_dir.rstrip("/")), "arm": arm, "label": label,
            "sessionId": summary["session_id"], "revylSessionId": run["session_id"],
            "logs": f"data/holes/{app}/{arm}.jsonl", "video": f"data/holes/{app}/{arm}.mp4",
            "videoStartEpochMs": summary["alignment"]["aligned_video_start_epoch_ms"],
            "endEpochMs": run["end_epoch_ms"], "taps": taps(run_dir),
            "walks": [round(w["wall"] - w["ms"]) for w in walks], "holes": holes,
            "longestSdkGapMs": max((g["sdkMs"] for g in gaps), default=0),
            "longestWalkGapMs": max((g["endMs"] - g["startMs"] for g in gaps), default=0)}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--pair", action="append", required=True, metavar="APP=BEFORE_DIR,AFTER_DIR")
    parser.add_argument("--out", required=True)
    parser.add_argument("--before-label", default="before: dev/session-replay c1fee991")
    parser.add_argument("--after-label", default="after: capture-hole fix 8df1b284")
    a = parser.parse_args()
    entries = []
    for spec in a.pair:
        app, dirs = spec.split("=", 1)
        before, after = dirs.split(",")
        entries.append({"app": app, "before": build_run(app, "before", before, a.out, a.before_label),
                        "after": build_run(app, "after", after, a.out, a.after_label)})
    with open(os.path.join(a.out, "data", "holes.json"), "w") as f:
        json.dump(entries, f, indent=1)
    for e in entries:
        print(e["app"], *(f"{arm} {e[arm]['id']}: {len(e[arm]['holes'])} holes, {len(e[arm]['walks'])} walks" for arm in ("before", "after")))


if __name__ == "__main__":
    main()
