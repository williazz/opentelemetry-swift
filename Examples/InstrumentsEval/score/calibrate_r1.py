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
import json
import math
import os
import statistics

import otlp
import stats
from agent_equivalence import RATE_MARGIN, earlier_processes


def describe_run(path):
    """Legacy presence/count inputs for calibrate_r1.py only."""
    with open(os.path.join(path, "run.json")) as f:
        info = json.load(f)
    if info.get("failed"):
        return {"ok": False}
    spans = otlp.spans(path)
    earlier = earlier_processes(info["scenario"], spans, info.get("record_started_ns"))
    records = collections.defaultdict(lambda: {"count": 0})
    for kind, rows, key in (("span", spans, "name"), ("log", otlp.logs(path), "event_name")):
        for row in rows:
            if row["resource"].get("process.pid") not in earlier:
                records[kind, row["scope"], row[key] or ""]["count"] += 1
    return {"scenario": info["scenario"], "ok": bool(records), "records": records}


def core(runs):
    return set.intersection(*(set(r["records"]) for r in runs)) if runs else set()


def calibration_rule(base, other, base_name, name, margin=None):
    """Historical calibration only (amendment 3). A signal whose manual per-run count has p50 <= 1 passes when the arm's
    presence rate lies inside manual's Wilson 95 % interval, widened by `margin`; every other
    signal must be present in every run of one arm exactly when it is in every run of the other."""
    margin = RATE_MARGIN if margin is None else margin
    passed, notes = True, []
    names = set().union(*(r["records"] for r in base + other))
    sparse = {n for n in names if statistics.median([r["records"][n]["count"] if n in r["records"] else 0
                                                     for r in base]) <= 1}
    for n in sorted(sparse):
        k_base = sum(n in r["records"] for r in base)
        k_other = sum(n in r["records"] for r in other)
        low, high = stats.wilson(k_base, len(base))
        rate = k_other / len(other)
        inside = low - margin - 1e-9 <= rate <= high + margin + 1e-9
        passed &= inside
        if not inside or k_base != len(base) or k_other != len(other):
            notes.append(f"{n} rate {k_other}/{len(other)} vs {base_name} {k_base}/{len(base)}, "
                         f"interval [{low - margin:.2f}, {high + margin:.2f}]{'' if inside else ' OUTSIDE'}")
    base_names, other_names = core(base) - sparse, core(other) - sparse
    missing, extra = base_names - other_names, other_names - base_names
    if missing or extra:
        passed = False
        notes.append(f"missing {sorted(missing)}, extra {sorted(extra)}")
    return passed, notes


def load(root):
    by_scenario = collections.defaultdict(list)
    for name in sorted(os.listdir(root)):
        path = os.path.join(root, name)
        if not os.path.isfile(os.path.join(path, "run.json")):
            continue
        run = describe_run(path)
        if run["ok"]:
            run["id"] = path
            by_scenario[run["scenario"]].append(run)
    return by_scenario


def every_run_rule(base, other):
    missing = core(base) - core(other)
    extra = core(other) - core(base)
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

    print(f"## A/A: {args.b} vs {args.a}")
    for scenario in scenarios:
        ok, names = every_run_rule(a[scenario], b[scenario])
        print(f"- {scenario} every-run rule: {'pass' if ok else 'FAIL'}{'' if ok else ' ' + str(names)}")
    for margin in margins:
        results = {s: calibration_rule(a[s], b[s], "A", "B", margin) for s in scenarios}
        failing = {s: [n for n in notes if "OUTSIDE" in n or n.startswith("missing")] for s, (_, notes) in results.items()}
        print(f"- rate rule, margin {margin:.2f}: {'pass' if all(r[0] for r in results.values()) else 'FAIL'}")
        for s, notes in failing.items():
            for note in notes:
                print(f"    {s} {note}")

    print(f"## Power: B with a signal removed from {round(args.drop * 100)}% of its runs, vs A")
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
                ok, _ = calibration_rule(base, mutated, "A", "B", margin)
                caught[margin] += not ok
                row.append(f"{margin:.2f}:{'caught' if not ok else 'missed'}")
            print(f"- {scenario} {n}: B {len(having)}/{len(other)} -> {len(having) - drop}/{len(other)}, "
                  f"A {sum(n in r['records'] for r in base)}/{len(base)}; {' '.join(row)}")
    for margin in margins:
        print(f"- margin {margin:.2f} catches {caught[margin]} of {trials}")


if __name__ == "__main__":
    main()
