#!/usr/bin/env python3
"""Summarises capture-walk-bench results for one metric (default walk_ms_median): per pair, the median of the per-session medians per arm,
their ratio fix/base and a 95 % percentile bootstrap CI of the ratio (resampling sessions per arm)."""
import random
import re
import statistics
import sys

RESAMPLES = 10_000
THRESHOLD = 1.10


def load(path, metric):
    pairs = {}
    for line in open(path):
        fields = dict(re.findall(r"(\w+)=(\S+)", line))
        if "pair" not in fields or metric not in fields:
            continue
        arms = pairs.setdefault(fields["pair"], {"base": [], "fix": [], "sha": {}})
        arms[fields["arm"]].append(float(fields[metric]))
        arms["sha"][fields["arm"]] = fields["sha"][:8]
    return pairs


def main():
    metric = sys.argv[2] if len(sys.argv) > 2 else "walk_ms_median"
    pairs = load(sys.argv[1], metric)
    print(f"{metric}")
    rng = random.Random(7480)
    print("| pair | base → fix | n | base ms | fix ms | ratio | 95 % CI | verdict |")
    print("|---|---|---|---|---|---|---|---|")
    for name, arms in pairs.items():
        base, fix = arms["base"], arms["fix"]
        ratio = statistics.median(fix) / statistics.median(base)
        ratios = sorted(
            statistics.median(rng.choices(fix, k=len(fix))) / statistics.median(rng.choices(base, k=len(base)))
            for _ in range(RESAMPLES)
        )
        low, high = ratios[int(0.025 * RESAMPLES)], ratios[int(0.975 * RESAMPLES) - 1]
        fails = ratio > THRESHOLD and low > 1
        verdict = "FAIL (> +10 %, CI excludes 0)" if fails else "pass"
        print(f"| {name} | {arms['sha'].get('base')} → {arms['sha'].get('fix')} | {len(base)}/{len(fix)} | "
              f"{statistics.median(base):.3f} | {statistics.median(fix):.3f} | {ratio:.3f} | [{low:.3f}, {high:.3f}] | {verdict} |")


if __name__ == "__main__":
    main()
