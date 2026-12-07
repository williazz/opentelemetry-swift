#!/usr/bin/env python3
"""Aggregates the replay gap experiment: per app and arm, capture and viewer effects, ablation, guardrails.

    python eval/gap_report.py <runs_root> [<runs_root> ...] --out <dir>

Reads every measured run (no `"measured": 0`) whose run id starts with an app prefix: wk Wikipedia,
ic Ice Cubes, hn HackerNewsDemo, ig Ignite, wd Wonderous. Each run needs eval/summary.json and
eval/gap-cost.json, plus eval/motion-{step,compose,v1}.json unless its arm is off.

V0 is the step viewer for c0 and composeAt for every C1 arm. Writes runs.csv (one row per run),
arms.csv (p50 and order-statistic 95 % CI per app, arm and metric) and effects.csv:

- capture: c1 minus c0 on V0, and each ablation arm against c1, as differences of medians with a
  95 % percentile bootstrap CI (10 000 resamples, seed 47800);
- viewer: v1 minus V0, the median of paired per-run differences with an order-statistic CI;
- cost: c1 minus c0, c1 minus off and c0 minus off, as differences of medians;
- compare: for each `--compare X-Y`, arm X minus arm Y on fidelity and cost, as differences of
  medians.

Pixel-diff effects (capture, ablation on motion pixel diff, and compare) are drawn from their own bootstrap
stream, seeded the same, so adding them leaves every earlier effect's CI unchanged.
"""
from __future__ import annotations

import argparse
import csv
import json
import random
from pathlib import Path
from typing import Any

import fidelity as fx

APPS = {"wk": "wikipedia", "ic": "icecubes", "hn": "hackernews", "ig": "ignite", "wd": "wonderous"}
VIEWERS = ("step", "compose", "v1")
BOOTSTRAP_SEED = 47800
BOOTSTRAP_RESAMPLES = 10_000
FIDELITY = ("text_recall", "recall_iou50", "screen_agreement", "ssim_edges")
COST = {"main_thread_share": ("cost", "main_thread_share"), "main_thread_ms_per_walk": ("cost", "main_thread_ms_per_walk"),
        "logs_wire_kb_per_min": ("cost", "v1_logs_wire_bytes_per_min"), "walks": ("cost", "walks")}
PIXEL = tuple(f"{m}_{w}" for m in ("pixel_diff", "mae_rgb", "pixel_diff_boxes", "mae_rgb_boxes") for w in ("motion", "still"))
MOTION_KEYS = ("ssim_edges_motion", "ssim_edges_still", "replay_changes_per_s_motion", "shift_pt_motion", *PIXEL)
GAP_COST = ("walk_ms_interval_p50", "walk_ms_interval_p99", "walk_ms_max", "slow_walk_records", "body_kb_per_min_motion",
            "body_kb_per_min_still", "rss_mb_p50", "deferred_ms_max", "turn_ms_max", "slow_turn_records", "walk_gap_ms_max", "stall_gaps")


def p50_of(value: Any) -> float | None:
    if isinstance(value, dict):
        return value.get("p50", value.get("rate"))
    return value


def run_row(run_dir: Path) -> dict[str, Any] | None:
    run_path = run_dir / "run.json"
    if not run_path.exists():
        return None
    run = json.loads(run_path.read_text())
    app = APPS.get(run_dir.name[:2])
    if app is None or run.get("measured") == 0:
        return None
    arm = run.get("arm")
    row: dict[str, Any] = {"run_id": run_dir.name, "app": app, "arm": arm, "session_id": run.get("session_id"),
                           "build_version_id": run.get("build_version_id")}
    summary_path = run_dir / "eval" / "summary.json"
    summary = json.loads(summary_path.read_text()) if summary_path.exists() else {}
    row["status"] = summary.get("status", "unscored")
    cost = summary.get("cost", {})
    for name, (section, key) in COST.items():
        value = summary.get(section, {}).get(key)
        row[name] = value / 1024 if name == "logs_wire_kb_per_min" and value is not None else value
    row["app_cpu_p50"] = (cost.get("app_cpu_percent") or {}).get("p50")
    overall = (summary.get("per_screen") or {}).get("all", {})
    for name in FIDELITY:
        row[name] = p50_of(overall.get(name))
    gap_path = run_dir / "eval" / "gap-cost.json"
    gap = json.loads(gap_path.read_text()) if gap_path.exists() else {}
    for name in GAP_COST:
        row[name] = gap.get(name)
    for viewer in VIEWERS:
        path = run_dir / "eval" / f"motion-{viewer}.json"
        motion = json.loads(path.read_text()) if path.exists() else {}
        for key in MOTION_KEYS:
            row[f"{viewer}_{key}"] = motion.get(key)
    v0 = "compose" if arm.startswith("c1") else "step"
    for key in MOTION_KEYS:
        row[f"v0_{key}"] = row.get(f"{v0}_{key}")
    return row


def values(rows: list[dict[str, Any]], metric: str) -> list[float]:
    return [r[metric] for r in rows if isinstance(r.get(metric), (int, float))]


def bootstrap_median_diff(a: list[float], b: list[float], rng: random.Random) -> tuple[float, float, float] | None:
    if len(a) < 6 or len(b) < 6:
        return None
    diffs = sorted(fx.quantile([rng.choice(a) for _ in a], 0.5) - fx.quantile([rng.choice(b) for _ in b], 0.5)
                   for _ in range(BOOTSTRAP_RESAMPLES))
    return (fx.quantile(a, 0.5) - fx.quantile(b, 0.5), diffs[int(0.025 * len(diffs))], diffs[int(0.975 * len(diffs)) - 1])


METRICS = (["v0_ssim_edges_motion", "v0_ssim_edges_still", "v1_ssim_edges_motion", "v1_ssim_edges_still",
            "step_ssim_edges_motion", "compose_ssim_edges_motion", "v0_replay_changes_per_s_motion",
            "v1_replay_changes_per_s_motion", "v0_shift_pt_motion", "v1_shift_pt_motion"]
           + [f"{v}_{m}" for v in ("v0", "v1") for m in PIXEL]
           + list(FIDELITY) + list(COST) + ["app_cpu_p50"] + list(GAP_COST))
COST_METRICS = ["main_thread_share", "main_thread_ms_per_walk", "logs_wire_kb_per_min", "app_cpu_p50",
                "walk_ms_interval_p99", "body_kb_per_min_motion", "rss_mb_p50"]
COMPARE_METRICS = ["v0_ssim_edges_motion", "v0_ssim_edges_still", "v1_ssim_edges_motion", "v1_ssim_edges_still",
                   *FIDELITY,
                   *COST_METRICS, "walk_ms_max", "slow_walk_records", "turn_ms_max", "slow_turn_records",
                   "walk_gap_ms_max", "stall_gaps"]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("roots", type=Path, nargs="+")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--compare", action="append", default=[], metavar="X-Y", help="arm X minus arm Y on fidelity and cost")
    a = parser.parse_args()
    rows = [row for root in a.roots for run_dir in sorted(root.iterdir()) if run_dir.is_dir()
            for row in [run_row(run_dir)] if row]
    a.out.mkdir(parents=True, exist_ok=True)
    fields = list(rows[0].keys())
    with (a.out / "runs.csv").open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)

    groups = fx.group_by(rows, lambda r: f"{r['app']}|{r['arm']}")
    with (a.out / "arms.csv").open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["app", "arm", "metric", "n", "failures", "p50", "p90", "min", "max", "sd", "ci_low", "ci_high", "ci_level"])
        for key, group in sorted(groups.items()):
            app, arm = key.split("|")
            for metric in METRICS:
                v = values(group, metric)
                if not v:
                    continue
                low, high, level = fx.median_ci(v)
                stats = fx.spread(v)
                failures = sum(1 for r in group if r["status"] not in ("ok", "no_replay"))
                writer.writerow([app, arm, metric, len(v), failures, stats["p50"], stats["p90"], stats["min"], stats["max"],
                                 stats["sd"], low, high, level])

    rng = random.Random(BOOTSTRAP_SEED)
    effects: list[list[Any]] = []
    apps = sorted({r["app"] for r in rows})
    for app in apps:
        arm_rows = {arm: groups.get(f"{app}|{arm}", []) for arm in {r["arm"] for r in rows if r["app"] == app}}
        comparisons = [("capture", "c1", "c0", m) for m in ["v0_ssim_edges_motion", "v0_ssim_edges_still", "v1_ssim_edges_motion",
                                                            "text_recall", "recall_iou50", "screen_agreement",
                                                            "v0_replay_changes_per_s_motion", "v0_shift_pt_motion"]]
        comparisons += [("ablation", "c1", arm, m) for arm in sorted(arm_rows) if arm.startswith("c1-")
                        for m in ["v0_ssim_edges_motion", "v0_replay_changes_per_s_motion"] + COST_METRICS]
        comparisons += [("cost", x, y, m) for x, y in [("c1", "c0"), ("c1", "off"), ("c0", "off")] for m in COST_METRICS]
        comparisons += [("compare", x, y, m) for spec in a.compare for x, y in [spec.split("-", 1)] for m in COMPARE_METRICS]
        for kind, x, y, metric in comparisons:
            if x not in arm_rows or y not in arm_rows:
                continue
            result = bootstrap_median_diff(values(arm_rows[x], metric), values(arm_rows[y], metric), rng)
            if result:
                effects.append([app, kind, f"{x} - {y}", metric, len(values(arm_rows[x], metric)),
                                len(values(arm_rows[y], metric)), *result])
        for arm, group in sorted(arm_rows.items()):
            if arm == "off":
                continue
            for metric in ("ssim_edges_motion", "ssim_edges_still", "replay_changes_per_s_motion", *PIXEL):
                paired = [r[f"v1_{metric}"] - r[f"v0_{metric}"] for r in group
                          if isinstance(r.get(f"v1_{metric}"), (int, float)) and isinstance(r.get(f"v0_{metric}"), (int, float))]
                if len(paired) >= 6:
                    low, high, _ = fx.median_ci(paired)
                    effects.append([app, "viewer", f"{arm}: v1 - v0", metric, len(paired), len(paired),
                                    fx.quantile(paired, 0.5), low, high])
    pixel_rng = random.Random(BOOTSTRAP_SEED)
    for app in apps:
        arm_rows = {arm: groups.get(f"{app}|{arm}", []) for arm in {r["arm"] for r in rows if r["app"] == app}}
        comparisons = [("capture", "c1", "c0", f"{v}_{m}") for v in ("v0", "v1") for m in PIXEL]
        comparisons += [("ablation", "c1", arm, "v0_pixel_diff_motion") for arm in sorted(arm_rows) if arm.startswith("c1-")]
        comparisons += [("compare", x, y, f"{v}_{m}") for spec in a.compare for x, y in [spec.split("-", 1)]
                        for v in ("v0", "v1") for m in PIXEL]
        for kind, x, y, metric in comparisons:
            if x not in arm_rows or y not in arm_rows:
                continue
            result = bootstrap_median_diff(values(arm_rows[x], metric), values(arm_rows[y], metric), pixel_rng)
            if result:
                effects.append([app, kind, f"{x} - {y}", metric, len(values(arm_rows[x], metric)),
                                len(values(arm_rows[y], metric)), *result])
    with (a.out / "effects.csv").open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["app", "kind", "comparison", "metric", "n_a", "n_b", "effect", "ci_low", "ci_high"])
        writer.writerows(effects)
    print(f"{len(rows)} runs, {len(effects)} effects -> {a.out}")


if __name__ == "__main__":
    main()
