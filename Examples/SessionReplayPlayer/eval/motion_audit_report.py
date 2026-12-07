"""Summarizes motion_audit.py results per motion class across runs.

    python eval/motion_audit_report.py <run_dir>... --viewers step,v1 [--out dir]

For each class it counts events and apps, the captured replay records inside each event's motion, the
recording's own timing (from the action to 10 % and to 90 % of the motion's progress), and per viewer the
median held share, the share of events whose motion the replay misses, the median |lag|, the median progress
error and relative velocity error, a severity (the median progress error over events the replay shows at all) and the share it misses, with order-statistic 95 % confidence intervals for the medians. Classes rank by
events per tour times the --rank-viewer's severity, and separately by missed events per tour, which no
viewer can fix. Writes
<out>/classes.csv, <out>/events.csv and <out>/classes.md.
"""
from __future__ import annotations

import argparse
import csv
import json
from pathlib import Path
from typing import Any

import fidelity as fx

APP_OF_SCENARIO: dict[str, str] = {"wikipedia-v1": "wikipedia", "tour-v1": "hackernews", "wonderous-v1": "wonderous",
                                   "icecubes-v1": "icecubes", "ignite-v1": "ignite"}


def record_times(logs: Path) -> list[float]:
    """Epoch ms of every replay snapshot or mutation record."""
    out: list[float] = []
    for line in logs.read_text().splitlines():
        if not line.strip():
            continue
        for resource in json.loads(line).get("resourceLogs", []):
            for scope in resource.get("scopeLogs", []):
                for record in scope.get("logRecords", []):
                    text = (record.get("body") or {}).get("stringValue") or ""
                    if not text.startswith("{") or '"ts"' not in text:
                        continue
                    try:
                        body = json.loads(text)
                    except json.JSONDecodeError:
                        continue
                    if any(k in body for k in ("wf", "add", "rm", "up")):
                        out.append(float(body["ts"]))
    return sorted(out)


def crossing(times: list[float], progress: list[float], level: float) -> float | None:
    for t, p in zip(times, progress):
        if p >= level:
            return t
    return None


def median_ci(values: list[float]) -> str:
    clean = [v for v in values if v is not None]
    if not clean:
        return "–"
    m = fx.quantile(clean, 0.5)
    lo, hi, _ = fx.median_ci(clean)
    fmt = (lambda v: f"{v:.2f}") if abs(m) < 10 else (lambda v: f"{v:.0f}")
    return f"{fmt(m)} [{fmt(lo)}, {fmt(hi)}]" if lo is not None else fmt(m)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("runs", type=Path, nargs="+")
    parser.add_argument("--viewers", default="step,v1")
    parser.add_argument("--rank-viewer", default="v1", help="the viewer whose severity ranks the classes")
    parser.add_argument("--out", type=Path, default=Path("motion-audit"))
    args = parser.parse_args()
    viewers = args.viewers.split(",")
    events: list[dict[str, Any]] = []
    runs_per_app: dict[str, int] = {}
    for run_dir in args.runs:
        video_path = run_dir / "eval" / "audit-video.json"
        if not video_path.exists() or not all((run_dir / "eval" / f"audit-{v}.json").exists() for v in viewers):
            continue
        run = json.loads((run_dir / "run.json").read_text())
        app = APP_OF_SCENARIO.get(run.get("scenario"), run.get("scenario"))
        runs_per_app[app] = runs_per_app.get(app, 0) + 1
        video = json.loads(video_path.read_text())
        start = video["alignment"]["start_epoch_ms"]
        records = record_times(run_dir / "logs.jsonl")
        scored = {v: {e["event"]: e for e in json.loads((run_dir / "eval" / f"audit-{v}.json").read_text())["events"]} for v in viewers}
        for e in video["events"]:
            moving = [t for t, a in zip(e["epochs"], e["activity"]) if a > 0.002]
            row: dict[str, Any] = {"run_id": run_dir.name, "app": app, "event": e["index"], "step": e["step"],
                                   "motion": e["motion"], "moving_frames": len(moving)}
            if moving:
                row["motion_ms"] = round(moving[-1] - moving[0])
                row["records_in_motion"] = sum(1 for t in records if moving[0] <= t <= moving[-1])
                if e["progress"]:
                    action = e["epochs"][0] + 100 if e["index"] else None
                    t10, t90 = crossing(e["epochs"], e["progress"], 0.1), crossing(e["epochs"], e["progress"], 0.9)
                    row["to10_ms"] = round(t10 - action) if t10 is not None and action is not None else None
                    row["to90_ms"] = round(t90 - action) if t90 is not None and action is not None else None
            for v in viewers:
                s = scored[v].get(e["index"], {})
                for key in ("held_share", "missing", "lag_ms", "progress_error", "relative_velocity_error", "shift_velocity_error_p50"):
                    row[f"{v}_{key}"] = s.get(key)
            events.append(row)
    args.out.mkdir(parents=True, exist_ok=True)
    keys = sorted({k for r in events for k in r}, key=lambda k: list(events[0]).index(k) if k in events[0] else 99)
    with (args.out / "events.csv").open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=keys)
        writer.writeheader()
        writer.writerows(events)
    total_runs = sum(runs_per_app.values())
    classes: list[dict[str, Any]] = []
    for motion in sorted({r["motion"] for r in events}):
        rows = [r for r in events if r["motion"] == motion and r["moving_frames"]]
        if not rows:
            continue
        apps = sorted({r["app"] for r in rows})
        per_run = sum(1 / runs_per_app[r["app"]] for r in rows)
        out: dict[str, Any] = {"motion": motion, "events": len(rows), "apps": len(apps), "app_names": " ".join(apps),
                               "per_tour": round(per_run / len(runs_per_app), 2),
                               "records_in_motion": median_ci([r.get("records_in_motion") for r in rows]),
                               "motion_ms": median_ci([r.get("motion_ms") for r in rows]),
                               "to10_ms": median_ci([r.get("to10_ms") for r in rows]),
                               "to90_ms": median_ci([r.get("to90_ms") for r in rows])}
        for v in viewers:
            missing = [bool(r.get(f"{v}_missing")) for r in rows if r.get(f"{v}_missing") is not None]
            out[f"{v}_held"] = median_ci([r.get(f"{v}_held_share") for r in rows])
            out[f"{v}_missing"] = f"{sum(missing)}/{len(missing)}"
            out[f"{v}_abs_lag_ms"] = median_ci([abs(r[f"{v}_lag_ms"]) for r in rows if r.get(f"{v}_lag_ms") is not None])
            out[f"{v}_progress_err"] = median_ci([r.get(f"{v}_progress_error") for r in rows])
            out[f"{v}_rel_vel_err"] = median_ci([r.get(f"{v}_relative_velocity_error") for r in rows])
            captured = [r[f"{v}_progress_error"] for r in rows if not r.get(f"{v}_missing") and r.get(f"{v}_progress_error") is not None]
            out[f"{v}_severity"] = round(fx.quantile(captured, 0.5), 3) if captured else None
            out[f"{v}_missing_share"] = round(sum(missing) / len(missing), 3) if missing else None
        out["rank_score"] = round(out["per_tour"] * (out.get(f"{args.rank_viewer}_severity") or 0), 3)
        out["missed_per_tour"] = round(out["per_tour"] * (out.get(f"{args.rank_viewer}_missing_share") or 0), 3)
        out["missed_by_app"] = " ".join(f"{a}:{sum(1 for r in rows if r['app'] == a and r.get(f'{args.rank_viewer}_missing'))}/{sum(1 for r in rows if r['app'] == a)}" for a in apps)
        classes.append(out)
    classes.sort(key=lambda c: -c["rank_score"])
    with (args.out / "classes.csv").open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(classes[0]))
        writer.writeheader()
        writer.writerows(classes)
    cols = ["motion", "events", "apps", "per_tour", "records_in_motion", "motion_ms", "to90_ms"] + \
        [f"{v}_{k}" for v in viewers for k in ("held", "missing", "abs_lag_ms", "progress_err", "severity")] + ["rank_score", "missed_per_tour", "missed_by_app"]
    lines = [f"Runs: {total_runs} ({', '.join(f'{a} {n}' for a, n in sorted(runs_per_app.items()))}). Medians with 95 % CIs.", "",
             "| " + " | ".join(cols) + " |", "|" + "---|" * len(cols)]
    lines += ["| " + " | ".join(str(c.get(k, "")) for k in cols) + " |" for c in classes]
    (args.out / "classes.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
