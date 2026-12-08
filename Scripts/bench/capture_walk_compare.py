#!/usr/bin/env python3
"""Summarises capture-walk-bench results: per pair, the median of the per-session medians per arm,
their ratio fix/base and a 95 % percentile bootstrap CI of the ratio (resampling sessions per arm)."""
import random
import re
import statistics
import sys

RESAMPLES = 10_000
THRESHOLD = 1.10


def load(path):
    pairs = {}
    for line in open(path):
        fields = dict(re.findall(r"(\w+)=(\S+)", line))
        if "pair" not in fields:
            continue
        arms = pairs.setdefault(fields["pair"], {"base": [], "fix": [], "sha": {}})
        arms[fields["arm"]].append(float(fields["walk_ms_median"]))
        arms["sha"][fields["arm"]] = fields["sha"][:8]
    return pairs


def main():
    pairs = load(sys.argv[1])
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
