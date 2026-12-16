#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Overhead of the CPU, concurrency and energy branches: tour runs of the base app against runs
of the app with the branches, on the same phone, scored by `signals.overhead`.

  python3 score/cpu_ab.py --base <runs dir>... --treatment <runs dir>... [--scenario tour-noreplay] [--out <csv>]
  python3 score/cpu_ab.py --paired --base <runs>... --treatment <runs>... [--aa <runs>...]

`--paired` (cpu-thesis.md amendment 1) pairs the arms' runs of the same round, and gates the
median of the within-round differences: its 95 % bootstrap upper bound for CPU, main-thread
share, footprint and payload, the median itself for hangs, missed frames and hitches.

Prints, per phone and metric, the median of each arm, their difference with a 95 % bootstrap
interval (seed 1353), and the budget from plans/instruments-parity.md.
"""

import argparse
import collections
import csv
import glob
import os
import random
import statistics
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import run_data  # noqa: E402
import signals  # noqa: E402
import stats  # noqa: E402

# metric -> (budget on the treatment minus base difference, unit)
BUDGETS = {
    "cpu_per_s": (0.01, "cores"),
    "main_thread_share_pp": (0.2, "pp"),
    "footprint_p50_mb": (2.0, "MB"),
    "hangs": (0.0, "count"),
    "missed_frames": (0.0, "count"),
    "instrument_hitches": (0.0, "count"),
    "otlp_bytes_per_min": (20480.0, "B/min"),
}


# Counts gate on the median paired difference itself: a frame or hang dropped at random in either
# arm makes any interval on them straddle the budget of 0, even base against base.
POINT_GATED = {"hangs", "missed_frames", "instrument_hitches"}


def collect_rounds(roots, scenario):
    """{phone: {round: {metric: value}}}, for pairing the arms' runs of the same round."""
    by_phone = collections.defaultdict(dict)
    for root in roots:
        for directory in sorted(glob.glob(os.path.join(root, "r*-" + scenario))):
            run = run_data.Run(directory)
            if not run.aligned:
                continue
            phone = (run.info.get("udid_sha256") or "")[:8] or "simulator"
            by_phone[phone][run.info["round"]] = values_of(run)
    return by_phone


def values_of(run):
    _, metrics = signals.overhead(run)
    values = {m["metric"]: m.get("value") for m in metrics}
    window = next((m.get("window_s") for m in metrics if m["metric"] == "cpu_s"), None)
    if window and values.get("main_thread_cpu_s") is not None:
        values["main_thread_share_pp"] = values["main_thread_cpu_s"] / window * 100
    if window and values.get("otlp_bytes") is not None:
        values["otlp_bytes_per_min"] = values["otlp_bytes"] / window * 60
    return {k: float(v) for k, v in values.items() if isinstance(v, (int, float))}


def bootstrap_median(values, resamples=10_000, seed=1353):
    """95 % percentile-bootstrap interval for the median of `values`."""
    if len(values) < 2:
        return None, None
    rng = random.Random(seed)
    medians = sorted(statistics.median(values[rng.randrange(len(values))] for _ in values) for _ in range(resamples))
    return medians[int(0.025 * resamples)], medians[int(0.975 * resamples) - 1]


def paired(base, treatment, label):
    """Per phone and metric: the median of treatment − base over the rounds both arms ran."""
    rows = []
    for phone in sorted(set(base) & set(treatment)):
        rounds = sorted(set(base[phone]) & set(treatment[phone]))
        for name, (budget, unit) in BUDGETS.items():
            diffs = [treatment[phone][r][name] - base[phone][r][name] for r in rounds
                     if name in treatment[phone][r] and name in base[phone][r]]
            if not diffs:
                continue
            low, high = bootstrap_median(diffs)
            median = statistics.median(diffs)
            bound = median if name in POINT_GATED or high is None else high
            rows.append({"comparison": label, "phone": phone, "metric": name, "n_rounds": len(diffs),
                         "median_diff": median, "ci_low": low, "ci_high": high, "budget": budget, "unit": unit,
                         "gate": "median" if name in POINT_GATED else "ci_high",
                         "verdict": "pass" if bound <= budget else "fail",
                         "diffs": " ".join("%.5g" % d for d in diffs)})
            print("%-10s %-10s %-22s n=%d median diff %+.5f [%s, %s] budget %s %s (%s) -> %s" % (
                label, phone, name, len(diffs), median, low, high, budget, unit, rows[-1]["gate"], rows[-1]["verdict"]))
    return rows


def collect(roots, scenario):
    by_phone = collections.defaultdict(lambda: collections.defaultdict(list))
    for root in roots:
        for directory in sorted(glob.glob(os.path.join(root, "r*-" + scenario))):
            run = run_data.Run(directory)
            if not run.aligned:
                continue
            _, metrics = signals.overhead(run)
            values = {m["metric"]: m.get("value") for m in metrics}
            window = next((m.get("window_s") for m in metrics if m["metric"] == "cpu_s"), None)
            if window and values.get("main_thread_cpu_s") is not None:
                values["main_thread_share_pp"] = values["main_thread_cpu_s"] / window * 100
            if window and values.get("otlp_bytes") is not None:
                values["otlp_bytes_per_min"] = values["otlp_bytes"] / window * 60
            phone = (run.info.get("udid_sha256") or "")[:8] or "simulator"
            for name, value in values.items():
                if value is not None:
                    by_phone[phone][name].append(float(value))
    return by_phone


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", nargs="+", required=True)
    parser.add_argument("--treatment", nargs="+", required=True)
    parser.add_argument("--aa", nargs="+", help="base build again, run in the same rounds: reported, not gated")
    parser.add_argument("--paired", action="store_true", help="amendment 1: treatment − base within each round")
    parser.add_argument("--scenario", default="tour-noreplay")
    parser.add_argument("--out")
    args = parser.parse_args()
    if args.paired:
        base = collect_rounds(args.base, args.scenario)
        rows = paired(base, collect_rounds(args.treatment, args.scenario), "treatment")
        if args.aa:
            rows += paired(base, collect_rounds(args.aa, args.scenario), "a/a")
        if args.out and rows:
            with open(args.out, "w", newline="") as f:
                writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
                writer.writeheader()
                writer.writerows(rows)
        return
    base, treatment = collect(args.base, args.scenario), collect(args.treatment, args.scenario)
    rows = []
    for phone in sorted(set(base) & set(treatment)):
        for name, (budget, unit) in BUDGETS.items():
            a, b = treatment[phone].get(name, []), base[phone].get(name, [])
            if not a or not b:
                continue
            low, high = stats.bootstrap_median_difference(a, b)
            difference = statistics.median(a) - statistics.median(b)
            verdict = "pass" if (high if high is not None else difference) <= budget else "fail"
            rows.append({"phone": phone, "metric": name, "n_base": len(b), "n_treatment": len(a),
                         "base_p50": statistics.median(b), "treatment_p50": statistics.median(a),
                         "difference": difference, "ci_low": low, "ci_high": high, "budget": budget,
                         "unit": unit, "verdict": verdict})
            print("%-10s %-22s base %.4f treat %.4f diff %+.4f [%s, %s] budget %s %s -> %s" % (
                phone, name, statistics.median(b), statistics.median(a), difference, low, high, budget, unit, verdict))
    if args.out:
        with open(args.out, "w", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()) if rows else ["phone"])
            writer.writeheader()
            writer.writerows(rows)


if __name__ == "__main__":
    main()
