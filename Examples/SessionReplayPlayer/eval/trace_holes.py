"""Capture holes from session.replay.trace records, and the capture-holes round's report.

Usage:
  trace_holes.py RUN_DIR...                    per-run holes as JSON lines
  trace_holes.py --report ROOT... --out DIR    per-app, per-arm table and after-minus-before effects

A walk gap is the time between two consecutive walk starts, counted only when both walks ran with
the app active and no start or stop event came between them. Its SDK part is the gap minus the
firing tick's lateness beyond 15 % of its delay: lateness up to 15 % is the dispatch timer's own
leeway and belongs to the SDK, and lateness beyond it is the app's main thread holding the tick.
A hole is an SDK gap of at least 1000 ms. It is a main-queue stall instead when the gap minus the
longest main-queue ping lateness answered inside it is under 1000 ms: the app's main queue, not the
SDK, held capture for that long. Stalls are counted apart and left out of the SDK gap maximum."""
import argparse
import csv
import json
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import fidelity as fx

HOLE_MS = 1000.0
TIMER_LEEWAY = 0.15
APPS = {"wk": "wikipedia", "hn": "hackernews", "wd": "wonderous"}
BOOTSTRAP_SEED = 47800
BOOTSTRAP_RESAMPLES = 10_000


def traces(run_dir: Path) -> list[dict]:
    out = []
    path = run_dir / "logs.jsonl"
    if not path.exists():
        return out
    for line in path.open():
        for resource in json.loads(line).get("resourceLogs", []):
            for scope in resource.get("scopeLogs", []):
                for record in scope.get("logRecords", []):
                    if record.get("eventName") == "session.replay.trace":
                        out.append(json.loads(record["body"]["stringValue"]))
    return sorted(out, key=lambda body: body["w"])


def walk_gaps(walks: list[dict]) -> list[dict]:
    gaps = []
    main_late = [(event[0], event[2]) for walk in walks for event in walk["ev"] if event[1] == "mainLate"]
    for a, b in zip(walks, walks[1:]):
        kinds = {event[1] for event in b["ev"]}
        if a["app"] != "active" or b["app"] != "active" or "start" in kinds or "stop" in kinds:
            continue
        fires = [event for event in b["ev"] if event[1] == "fire"]
        late_ms = delay_ms = 0.0
        if fires:
            late_ms, token = fires[-1][2], fires[-1][3]
            delay_ms = next((event[2] for event in reversed(b["ev"]) if event[1] == "sched" and event[3] == token), 0.0)
        actual_ms = b["t"] - a["t"]
        sdk_ms = actual_ms - max(0.0, late_ms - TIMER_LEEWAY * delay_ms)
        stall_ms = max((late for at, late in main_late if a["t"] < at <= b["t"]), default=0.0)
        gaps.append({"walk": b["w"], "actual_ms": actual_ms, "sdk_ms": round(sdk_ms, 1), "late_ms": late_ms, "delay_ms": delay_ms,
                     "main_stall_ms": stall_ms, "main_queue_stall": sdk_ms >= HOLE_MS and actual_ms - stall_ms < HOLE_MS})
    return gaps


def run_holes(run_dir: Path) -> dict:
    walks = traces(run_dir)
    gaps = walk_gaps(walks)
    holes = [g for g in gaps if g["sdk_ms"] >= HOLE_MS and not g["main_queue_stall"]]
    stalls = [g for g in gaps if g["main_queue_stall"]]
    return {"run_id": run_dir.name, "walks": len(walks), "gaps": len(gaps), "sdk_holes": len(holes),
            "sdk_gap_ms_max": max((g["sdk_ms"] for g in gaps if not g["main_queue_stall"]), default=None),
            "main_queue_stalls": len(stalls), "main_queue_stall_ms_max": max((g["actual_ms"] for g in stalls), default=None),
            "gaps_over_1s": sum(g["actual_ms"] >= HOLE_MS for g in gaps),
            "main_thread_gaps_over_1s": sum(g["actual_ms"] >= HOLE_MS > g["sdk_ms"] for g in gaps),
            "holes": holes, "stalls": stalls}


def run_row(run_dir: Path) -> dict | None:
    run_path = run_dir / "run.json"
    app = APPS.get(run_dir.name[:2])
    if app is None or not run_path.exists():
        return None
    run = json.loads(run_path.read_text())
    if run.get("measured") == 0:
        return None
    row = {"app": app, "arm": run.get("arm"), **{k: v for k, v in run_holes(run_dir).items() if k != "holes"}}
    summary_path = run_dir / "eval" / "summary.json"
    summary = json.loads(summary_path.read_text()) if summary_path.exists() else {}
    motion_path = run_dir / "eval" / "motion-step.json"
    motion = json.loads(motion_path.read_text()) if motion_path.exists() else {}
    lag_p50_s = ((summary.get("lag") or {}).get("stats_s") or {}).get("p50")
    row.update({"status": summary.get("status", "unscored"),
                "pixel_diff_motion": motion.get("pixel_diff_motion"), "pixel_diff_still": motion.get("pixel_diff_still"),
                "lag_ms_p50": None if lag_p50_s is None else round(lag_p50_s * 1000, 1),
                "main_thread_share": (summary.get("cost") or {}).get("main_thread_share"),
                "main_thread_ms_per_walk": (summary.get("cost") or {}).get("main_thread_ms_per_walk")})
    return row


def numbers(rows: list[dict], metric: str) -> list[float]:
    return [r[metric] for r in rows if isinstance(r.get(metric), (int, float))]


def median_diff_ci(a: list[float], b: list[float], rng: random.Random) -> tuple[float, float, float] | None:
    if len(a) < 6 or len(b) < 6:
        return None
    diffs = sorted(fx.quantile([rng.choice(a) for _ in a], 0.5) - fx.quantile([rng.choice(b) for _ in b], 0.5)
                   for _ in range(BOOTSTRAP_RESAMPLES))
    return fx.quantile(a, 0.5) - fx.quantile(b, 0.5), diffs[int(0.025 * len(diffs))], diffs[int(0.975 * len(diffs)) - 1]


METRICS = ["sdk_holes", "sdk_gap_ms_max", "gaps_over_1s", "main_thread_gaps_over_1s", "walks", "pixel_diff_motion",
           "pixel_diff_still", "lag_ms_p50", "main_thread_share", "main_thread_ms_per_walk"]


def report(roots: list[Path], out: Path) -> None:
    rows = [row for root in roots for run_dir in sorted(root.iterdir()) if run_dir.is_dir() for row in [run_row(run_dir)] if row]
    out.mkdir(parents=True, exist_ok=True)
    with (out / "runs.csv").open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)
    groups = fx.group_by(rows, lambda r: f"{r['app']}|{r['arm']}")
    with (out / "arms.csv").open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["app", "arm", "metric", "n", "runs_with_any", "total", "p50", "ci_low", "ci_high", "min", "max"])
        for key, group in sorted(groups.items()):
            app, arm = key.split("|")
            for metric in METRICS:
                v = numbers(group, metric)
                if not v:
                    continue
                low, high, _ = fx.median_ci(v)
                writer.writerow([app, arm, metric, len(v), sum(x > 0 for x in v), round(sum(v), 4), fx.quantile(v, 0.5), low, high, min(v), max(v)])
    rng = random.Random(BOOTSTRAP_SEED)
    with (out / "effects.csv").open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["app", "metric", "after_minus_before", "ci_low", "ci_high"])
        for app in sorted({r["app"] for r in rows}):
            for metric in METRICS:
                effect = median_diff_ci(numbers(groups.get(f"{app}|after", []), metric), numbers(groups.get(f"{app}|before", []), metric), rng)
                if effect:
                    writer.writerow([app, metric, *[round(x, 4) for x in effect]])


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("dirs", type=Path, nargs="+")
    parser.add_argument("--report", action="store_true")
    parser.add_argument("--out", type=Path)
    a = parser.parse_args()
    if a.report:
        report(a.dirs, a.out)
    else:
        for run_dir in a.dirs:
            print(json.dumps(run_holes(run_dir)))


if __name__ == "__main__":
    main()
