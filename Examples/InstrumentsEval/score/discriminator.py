#!/usr/bin/env python3
"""Amendment 2 discriminator for theses/metrics-default-view.md: the test build without a View against the same build
with a `.*` View (an A/A pair of it), from score.py's metrics.csv for each arm:

    discriminator.py --none <score.py out> --all-a <score.py out> --all-b <score.py out>"""

import argparse
import csv
import os
import statistics
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stats  # noqa: E402

FRAME_BAR = 1
METRICS = ("missed_frames", "hitches")


def values(directory, name):
    with open(os.path.join(directory, "metrics.csv")) as f:
        return [float(r["value"]) for r in csv.DictReader(f)
                if r["signal"] == "overhead" and r["metric"] == name and r["value"] not in ("", "None")]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--none", required=True)
    parser.add_argument("--all-a", required=True)
    parser.add_argument("--all-b", required=True)
    args = parser.parse_args()
    for name in METRICS:
        none, a, b = values(args.none, name), values(args.all_a, name), values(args.all_b, name)
        low, high = stats.bootstrap_median_difference(none, a + b)
        aa_high = max(stats.bootstrap_median_difference(a, b)[1], stats.bootstrap_median_difference(b, a)[1])
        equivalence = FRAME_BAR if aa_high <= FRAME_BAR else aa_high
        if low > 0:
            verdict = "EXCESS HOLDS"
        elif high <= equivalence:
            verdict = "no excess"
        else:
            verdict = "inconclusive"
        print("%-14s none p50 %.1f (n=%d)  all p50 %.1f (n=%d)  CI [%.1f, %.1f]  A/A upper %.1f  equivalence bound %.1f: %s" % (
            name, statistics.median(none), len(none), statistics.median(a + b), len(a + b), low, high, aa_high,
            equivalence, verdict))


if __name__ == "__main__":
    main()
