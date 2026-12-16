#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Overhead of the CPU, concurrency and energy branches: tour runs of the base app against runs
of the app with the branches, on the same phone, scored by `signals.overhead`.

  python3 score/cpu_ab.py --base <runs dir>... --treatment <runs dir>... [--scenario tour-noreplay] [--out <csv>]

Prints, per phone and metric, the median of each arm, their difference with a 95 % bootstrap
interval (seed 1353), and the budget from plans/instruments-parity.md.
"""

import argparse
import collections
import csv
import glob
import os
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
    parser.add_argument("--scenario", default="tour-noreplay")
    parser.add_argument("--out")
    args = parser.parse_args()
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
