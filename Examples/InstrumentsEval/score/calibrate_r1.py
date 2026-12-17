#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Calibrates R1's rate rule (amendment 3 to theses/agent-launcher.md) on runs already recorded.

  score/calibrate_r1.py --a <runs> --b <runs> [--margins 0,0.05,0.1,0.15] [--drop 0.4]

A/A: arm A as base against arm B, under the every-run rule and the rate rule at each margin.
Power: for each signal the rate rule governs and B has in at least `drop` of its runs, B with the
signal removed from that share of its runs (the first ones, sorted by run id) against A.
"""

import argparse
import collections
import copy
import math
import statistics

import agent_equivalence as E


def load(root):
    by_scenario = collections.defaultdict(list)
    for path in E.run_dirs(root):
        run = E.describe_run(path)
        if run["ok"]:
            run["id"] = path
            by_scenario[run["scenario"]].append(run)
    return by_scenario


def every_run_rule(base, other):
    missing = E.core(base)[0] - E.core(other)[0]
    extra = E.core(other)[0] - E.core(base)[0]
    return not missing and not extra, sorted(missing | extra)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--a", required=True)
    parser.add_argument("--b", required=True)
    parser.add_argument("--margins", default="0,0.05,0.1,0.15")
    parser.add_argument("--drop", type=float, default=0.4)
    args = parser.parse_args()
    margins = [float(m) for m in args.margins.split(",")]
    a, b = load(args.a), load(args.b)
    scenarios = sorted(set(a) & set(b))

    print("## A/A: %s vs %s" % (args.b, args.a))
    for scenario in scenarios:
        ok, names = every_run_rule(a[scenario], b[scenario])
        print("- %s every-run rule: %s%s" % (scenario, "pass" if ok else "FAIL", "" if ok else " %s" % names))
    for margin in margins:
        results = {s: E.signal_set_rule(a[s], b[s], "A", "B", margin) for s in scenarios}
        failing = {s: [n for n in notes if "OUTSIDE" in n or n.startswith("missing")] for s, (_, notes) in results.items()}
        print("- rate rule, margin %.2f: %s" % (margin, "pass" if all(r[0] for r in results.values()) else "FAIL"))
        for s, notes in failing.items():
            for note in notes:
                print("    %s %s" % (s, note))

    print("## Power: B with a signal removed from %d%% of its runs, vs A" % round(args.drop * 100))
    caught = collections.Counter()
    trials = 0
    for scenario in scenarios:
        base, other = a[scenario], b[scenario]
        names = set().union(*(r["records"] for r in base + other))
        sparse = {n for n in names if statistics.median(
            [r["records"][n]["count"] if n in r["records"] else 0 for r in base]) <= 1}
        drop = math.ceil(args.drop * len(other) - 1e-9)
        for n in sorted(sparse):
            having = sorted((r for r in other if n in r["records"]), key=lambda r: r["id"])
            if len(having) < drop:
                continue
            mutated = copy.deepcopy(other)
            victims = {r["id"] for r in having[:drop]}
            for r in mutated:
                if r["id"] in victims:
                    del r["records"][n]
            trials += 1
            row = []
            for margin in margins:
                ok, _ = E.signal_set_rule(base, mutated, "A", "B", margin)
                caught[margin] += not ok
                row.append("%.2f:%s" % (margin, "caught" if not ok else "missed"))
            print("- %s %s: B %d/%d -> %d/%d, A %d/%d; %s" % (
                scenario, n, len(having), len(other), len(having) - drop, len(other),
                sum(n in r["records"] for r in base), len(base), " ".join(row)))
    for margin in margins:
        print("- margin %.2f catches %d of %d" % (margin, caught[margin], trials))


if __name__ == "__main__":
    main()
