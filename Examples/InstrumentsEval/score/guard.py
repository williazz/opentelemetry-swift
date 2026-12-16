#!/usr/bin/env python3
"""Smoothness guard for theses/metrics-default-view.md Amendment 1: a test arm against two interleaved base arms
(an A/A pair), from score.py's metrics.csv for each arm:

    guard.py --test <score.py out> --base-a <score.py out> --base-b <score.py out>"""

import argparse
import csv
import os
import statistics
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stats  # noqa: E402

FRAME_BAR = 3
FRAME_METRICS = ("missed_frames", "hitches")
COUNT_METRICS = ("hangs", "instrument_hitches")


def values(directory, name):
    with open(os.path.join(directory, "metrics.csv")) as f:
        return [float(r["value"]) for r in csv.DictReader(f)
                if r["signal"] == "overhead" and r["metric"] == name and r["value"] not in ("", "None")]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--test", required=True)
    parser.add_argument("--base-a", required=True)
    parser.add_argument("--base-b", required=True)
    args = parser.parse_args()
    for name in FRAME_METRICS:
        test, a, b = values(args.test, name), values(args.base_a, name), values(args.base_b, name)
        _, upper = stats.bootstrap_median_difference(test, a + b)
        _, aa_upper = stats.bootstrap_median_difference(a, b)
        _, ab_upper = stats.bootstrap_median_difference(b, a)
        calibrated = max(aa_upper, ab_upper) <= FRAME_BAR
        verdict = ("pass" if upper <= FRAME_BAR else "FAIL") if calibrated else "reported only (A/A exceeds the bar)"
        print("%-18s test p50 %.1f (n=%d)  base p50 %.1f (n=%d)  CI upper %.1f  A/A CI upper %.1f  bar %d: %s" % (
            name, statistics.median(test), len(test), statistics.median(a + b), len(a + b), upper,
            max(aa_upper, ab_upper), FRAME_BAR, verdict))
    for name in COUNT_METRICS:
        test, a, b = values(args.test, name), values(args.base_a, name), values(args.base_b, name)
        verdict = "pass" if sum(test) <= max(sum(a), sum(b)) else "FAIL"
        print("%-18s test total %d  base-a total %d  base-b total %d: %s" % (name, sum(test), sum(a), sum(b), verdict))


if __name__ == "__main__":
    main()
