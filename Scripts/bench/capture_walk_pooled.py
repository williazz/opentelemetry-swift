#!/usr/bin/env python3
"""Pools one metric of capture-walk-bench results across sessions (one results file per session).

The ratio is the fix arm's median over every alternation in every session divided by the base
arm's median. Its 95 % CI is a 10,000-resample percentile bootstrap that resamples whole
alternations (the base and fix runs of one iteration together) within each session, then pools.
Each session is also reported alone with the same resampling.

Usage: capture_walk_pooled.py --metric first_walk_ms --pair launch-stack session1.txt session2.txt
"""
import argparse
import random
import re
import statistics

RESAMPLES = 10_000
THRESHOLD = 1.10


def load(path, pair, metric):
    alternations = {}
    for line in open(path):
        fields = dict(re.findall(r"(\w+)=(\S+)", line))
        if fields.get("pair") != pair or metric not in fields:
            continue
        alternations.setdefault(int(fields["iteration"]), {})[fields["arm"]] = float(fields[metric])
    complete = [arms for _, arms in sorted(alternations.items()) if {"base", "fix"} <= arms.keys()]
    if len(complete) != len(alternations):
        raise SystemExit(f"{path}: {len(alternations) - len(complete)} incomplete alternations for {pair}")
    return complete


def ratio(sessions):
    base = [arms["base"] for session in sessions for arms in session]
    fix = [arms["fix"] for session in sessions for arms in session]
    return statistics.median(base), statistics.median(fix), statistics.median(fix) / statistics.median(base)


def bootstrap(sessions, rng):
    ratios = sorted(
        ratio([rng.choices(session, k=len(session)) for session in sessions])[2] for _ in range(RESAMPLES)
    )
    return ratios[int(0.025 * RESAMPLES)], ratios[int(0.975 * RESAMPLES) - 1]


def row(label, sessions, rng):
    base, fix, point = ratio(sessions)
    low, high = bootstrap(sessions, rng)
    n = sum(len(session) for session in sessions)
    verdict = "FAIL (> +10 %, CI excludes 1)" if point > THRESHOLD and low > 1 else "pass"
    return f"| {label} | {n} | {base:.3f} | {fix:.3f} | {point:.3f} | [{low:.3f}, {high:.3f}] | {verdict} |"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--metric", default="walk_ms_median")
    parser.add_argument("--pair", required=True)
    parser.add_argument("sessions", nargs="+")
    args = parser.parse_args()
    sessions = [load(path, args.pair, args.metric) for path in args.sessions]
    rng = random.Random(7480)
    print(f"{args.metric} ({args.pair})")
    print("| sessions | alternations | base ms | fix ms | ratio | 95 % CI | verdict |")
    print("|---|---|---|---|---|---|---|")
    print(row("pooled", sessions, rng))
    for index, session in enumerate(sessions, 1):
        print(row(f"session {index} alone", [session], rng))


if __name__ == "__main__":
    main()
