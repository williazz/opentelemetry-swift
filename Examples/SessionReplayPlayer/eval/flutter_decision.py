#!/usr/bin/env python3
"""Apply thesis-flutter.md's decision rule to one app's scored batch.

    python eval/flutter_decision.py <batch dir> [--out <json>]

Reads <batch dir>/batch.jsonl and, per run, eval/motion-v1.csv, eval/summary.json and
eval/flutter-cost.json. Prints per-arm medians, the 95 % bootstrap CI of each after - before
difference of medians (10,000 resamples, seed 1) and each rule's verdict.
"""

from __future__ import annotations

import argparse
import csv
import json
import random
import statistics
from pathlib import Path
from typing import Any

RESAMPLES: int = 10_000
SEED: int = 1
ARMS: tuple[str, ...] = ("before", "after", "private")


def run_metrics(run_dir: Path) -> dict[str, float | None]:
    with (run_dir / "eval" / "motion-v1.csv").open() as f:
        diffs = [float(row["pixel_diff"]) for row in csv.DictReader(f) if row["pixel_diff"]]
    summary: dict[str, Any] = json.loads((run_dir / "eval" / "summary.json").read_text())
    cost: dict[str, Any] = json.loads((run_dir / "eval" / "flutter-cost.json").read_text())
    everything: dict[str, Any] = summary["per_screen"]["all"]
    return {
        "pixel_diff": statistics.fmean(diffs),
        "lag_p50_s": (summary["lag"].get("stats_s") or {}).get("p50"),
        "touches_matched": summary["alignment"]["touches"]["matched"],
        "text_recall_p50": (everything.get("text_recall") or {}).get("p50"),
        "screen_agreement": (everything.get("screen_agreement") or {}).get("rate"),
        "box_recall_p50": (everything.get("recall_iou50") or {}).get("p50"),
        "dart_walk_share": cost["dart_walk_share"],
        "dart_walk_ms_max": cost["dart_walk_ms_max"],
        "main_thread_share": cost["main_thread_share"],
        "slow_build_share": cost["slow_build_share"],
        "raster_p90_ms": cost["raster_p90_ms"],
        "build_p90_ms": cost["build_p90_ms"],
        "replay_kb_per_min": cost["replay_kb_per_min"],
    }


def median_difference_ci(after: list[float], before: list[float]) -> tuple[float, float, float]:
    rng = random.Random(SEED)
    differences = sorted(
        statistics.median(rng.choices(after, k=len(after))) - statistics.median(rng.choices(before, k=len(before)))
        for _ in range(RESAMPLES))
    return (statistics.median(after) - statistics.median(before),
            differences[int(0.025 * RESAMPLES)], differences[int(0.975 * RESAMPLES) - 1])


def values(rows: list[dict[str, Any]], arm: str, metric: str) -> list[float]:
    return [r[metric] for r in rows if r["arm"] == arm and r[metric] is not None]


def median_or_none(numbers: list[float]) -> float | None:
    return statistics.median(numbers) if numbers else None


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("batch_dir", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    rows: list[dict[str, Any]] = []
    for line in (args.batch_dir / "batch.jsonl").read_text().splitlines():
        entry = json.loads(line)
        if entry["exit"] == 0:
            rows.append({"run_id": entry["run_id"], "arm": entry["arm"], **run_metrics(args.batch_dir / entry["run_id"])})
    metrics = [k for k in rows[0] if k not in ("run_id", "arm")]
    medians = {arm: {m: median_or_none(values(rows, arm, m)) for m in metrics} for arm in ARMS}
    n = {arm: sum(r["arm"] == arm for r in rows) for arm in ARMS}
    ci = {m: median_difference_ci(values(rows, "after", m), values(rows, "before", m))
          for m in ("pixel_diff", "slow_build_share", "raster_p90_ms", "build_p90_ms")}
    after_walk_share_max = max(values(rows, "after", "dart_walk_share"))
    rules = {
        "1_pixel_diff": ci["pixel_diff"][2] < 0,
        "2_lag": abs(medians["after"]["lag_p50_s"]) <= 0.25
        and medians["after"]["touches_matched"] >= medians["before"]["touches_matched"] - 1,
        "3_main_thread": after_walk_share_max <= 0.02 and medians["after"]["main_thread_share"] <= 0.02,
        "4_frames": ci["slow_build_share"][2] <= 0.02 and ci["raster_p90_ms"][2] <= 1.0,
    }
    result = {"n": n, "medians": medians,
              "after_minus_before": {m: dict(zip(("diff", "ci_low", "ci_high"), v)) for m, v in ci.items()},
              "after_dart_walk_share_max": after_walk_share_max, "rules": rules, "passes": all(rules.values()),
              "runs": rows}
    if args.out:
        args.out.write_text(json.dumps(result, indent=1) + "\n")
    print(json.dumps({k: v for k, v in result.items() if k != "runs"}, indent=1))


if __name__ == "__main__":
    main()
