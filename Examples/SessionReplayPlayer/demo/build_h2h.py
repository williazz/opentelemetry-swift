"""Builds the head-to-head page's data: per app, one representative C0 and C1 run from the gap experiment.

    python demo/build_h2h.py --runs-csv <gap report>/runs.csv --app wikipedia=<runs dir> ... --out <site dir>
        [--v1-dist <@otel-session-replay/core dist>]

The representative run of an arm is the one whose motion pixel diff is closest to the arm's median: the
step viewer's for C0, V1's for C1. Motion segments are the C0 run's runs of motion samples, labelled by the
scenario step they start in. Each cell's scores are the median pixel diff and edge SSIM of the motion
samples in its segment; the C1 run's segment is found through the matching scenario tap. Writes data/h2h.json and
data/h2h/<app>/, linking logs and the C0 recording, and copies the V1 renderer to v1/ when given.
"""
import argparse
import csv
import json
import os
import shutil
import statistics
from typing import Any

PLAYER_DIR: str = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MERGE_GAP_MS: float = 400
MINIMUM_SEGMENT_MS: float = 300
LEGACY_EVENT_PREFIX: str = '"app.replay.'
EVENT_PREFIX: str = '"session.replay.'


def representative(rows: list[dict[str, str]], app: str, arm: str, metric: str) -> str:
    group = [r for r in rows if r["app"] == app and r["arm"] == arm and r["status"] == "ok" and r[metric]]
    median = statistics.median(float(r[metric]) for r in group)
    return min(group, key=lambda r: abs(float(r[metric]) - median))["run_id"]


def motion_kind(step: dict[str, Any]) -> str:
    name, action = step["name"].lower(), step["action"]
    if "sheet" in name or "drawer" in name:
        return "sheet"
    if name.startswith(("back", "dismiss")):
        return "push/pop"
    if action == "type" or "keyboard" in name:
        return "keyboard"
    if "tab" in name:
        return "tab"
    if action == "swipe":
        return "scroll"
    if action == "wait":
        return "launch"
    return "push/pop"


def samples(run_dir: str, viewer: str, metric: str) -> list[tuple[float, bool, float]]:
    with open(os.path.join(run_dir, "eval", f"motion-{viewer}.csv")) as f:
        return [(float(r["app_ms"]), r["motion"] == "1", float(r[metric])) for r in csv.DictReader(f) if r.get(metric)]


def segments(points: list[tuple[float, bool, float]]) -> list[list[float]]:
    spans: list[list[float]] = []
    for t, moving, _ in points:
        if not moving:
            continue
        if spans and t - spans[-1][1] <= MERGE_GAP_MS:
            spans[-1][1] = t
        else:
            spans.append([t, t])
    return [s for s in spans if s[1] - s[0] >= MINIMUM_SEGMENT_MS]


def step_index(steps: list[dict[str, Any]], t: float) -> int:
    return max(0, max((i for i, s in enumerate(steps) if s["t_epoch_ms"] <= t), default=0))


def taps(run_dir: str) -> list[float]:
    """Device-clock time of each scenario action: the touch anchor's video start plus the action's
    start in the video. The driver's step times run 3-9 s ahead of the taps, by a different amount
    in each run, so they can't align two runs."""
    alignment = json.load(open(os.path.join(run_dir, "eval", "summary.json")))["alignment"]
    start = alignment["touches"]["video_start_epoch_ms"]
    actions = json.load(open(os.path.join(run_dir, "revyl", "timeline.json")))["actions"]
    return [start + a["video_timestamp_start"] * 1000 for a in actions if a.get("video_timestamp_start") is not None]


def mapped(t: float, taps_from: list[float], taps_to: list[float]) -> float:
    i = max((k for k, tap in enumerate(taps_from[:len(taps_to)]) if tap <= t), default=0)
    return taps_to[i] + t - taps_from[i]


def segment_median(points: list[tuple[float, bool, float]], start: float, end: float) -> float | None:
    values = [s for t, moving, s in points if moving and start <= t <= end]
    return round(statistics.median(values), 4) if values else None


def link(source: str, target: str) -> None:
    if os.path.lexists(target):
        os.remove(target)
    os.symlink(source, target)


def build_app(app: str, root: str, rows: list[dict[str, str]], out: str) -> dict[str, Any]:
    ids = {"c0": representative(rows, app, "c0", "step_pixel_diff_motion"), "c1": representative(rows, app, "c1", "v1_pixel_diff_motion")}
    dirs = {arm: os.path.join(root, run_id) for arm, run_id in ids.items()}
    runs = {arm: json.load(open(os.path.join(d, "run.json"))) for arm, d in dirs.items()}
    summary = json.load(open(os.path.join(dirs["c0"], "eval", "summary.json")))
    target = os.path.join(out, "data", "h2h", app)
    os.makedirs(target, exist_ok=True)
    entry: dict[str, Any] = {"app": app, "runs": {}}
    for arm, d in dirs.items():
        with open(os.path.join(d, "logs.jsonl")) as f:
            logs = f.read().replace(LEGACY_EVENT_PREFIX, EVENT_PREFIX)
        with open(os.path.join(target, f"{arm}.jsonl"), "w") as f:
            f.write(logs)
        replay_session = json.load(open(os.path.join(d, "eval", "summary.json")))["session_id"]
        entry["runs"][arm] = {"id": ids[arm], "sessionId": replay_session, "logs": f"data/h2h/{app}/{arm}.jsonl",
                              "taps": taps(d)}
    link(os.path.realpath(os.path.join(dirs["c0"], "recording.mp4")), os.path.join(target, "recording.mp4"))
    entry["video"] = f"data/h2h/{app}/recording.mp4"
    entry["videoStartEpochMs"] = summary["alignment"]["aligned_video_start_epoch_ms"]
    entry["alignment"] = {"method": summary["alignment"]["chosen"], "offsetMs": summary["alignment"]["offset_ms"]}
    entry["endEpochMs"] = runs["c0"]["end_epoch_ms"]
    cells = {"c0v0": (dirs["c0"], "step"), "c0v1": (dirs["c0"], "v1"), "c1v1": (dirs["c1"], "v1")}
    points = {(cell, metric): samples(d, viewer, metric) for cell, (d, viewer) in cells.items() for metric in ("ssim_edges", "pixel_diff")}
    steps0 = runs["c0"]["steps"]
    taps0, taps1 = entry["runs"]["c0"]["taps"], entry["runs"]["c1"]["taps"]
    entry["segments"] = []
    for start, end in segments(points[("c0v0", "ssim_edges")]):
        step = steps0[step_index(steps0, start)]
        window = {"c0v0": (start, end), "c0v1": (start, end), "c1v1": (mapped(start, taps0, taps1), mapped(end, taps0, taps1))}
        entry["segments"].append({
            "kind": motion_kind(step), "step": step["name"], "startMs": start, "endMs": end,
            **{key: {cell: segment_median(points[(cell, metric)], *window[cell]) for cell in cells}
               for key, metric in (("ssim", "ssim_edges"), ("pixel", "pixel_diff"))},
        })
    return entry


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--runs-csv", required=True)
    parser.add_argument("--app", action="append", required=True, metavar="APP=RUNS_DIR")
    parser.add_argument("--out", required=True)
    parser.add_argument("--v1-dist")
    a = parser.parse_args()
    rows = list(csv.DictReader(open(a.runs_csv)))
    apps = [build_app(app, root, rows, a.out) for app, root in (spec.split("=", 1) for spec in a.app)]
    with open(os.path.join(a.out, "data", "h2h.json"), "w") as f:
        json.dump(apps, f, indent=1)
    link(os.path.join(PLAYER_DIR, "h2h.html"), os.path.join(a.out, "h2h.html"))
    if a.v1_dist:
        shutil.rmtree(os.path.join(a.out, "v1"), ignore_errors=True)
        shutil.copytree(a.v1_dist, os.path.join(a.out, "v1"), ignore=shutil.ignore_patterns("*.d.ts", "*.map"))
    for app in apps:
        print(app["app"], app["runs"]["c0"]["id"], app["runs"]["c1"]["id"], len(app["segments"]), "segments")
    print("h2h.html")


if __name__ == "__main__":
    main()
