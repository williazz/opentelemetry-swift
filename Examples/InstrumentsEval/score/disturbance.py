#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Counts runs whose Instruments recording the app disturbed, for one arm against another: xctrace that did not stop,
or a trace that lost signposts. A run is affected when xctrace was killed or fewer than the scenario's five `sync`
signposts (three opening, two closing) reached the trace. Every attempt counts, re-runs included, so keep each first
attempt (rename it `<run>.attempt1`) before re-running in place.

  score/disturbance.py --on <runs dir>... --off <runs dir>... [--scenario tour-steady-noreplay]

Thesis: oslog-thesis-v2.md, rule 13.
"""

import argparse
import collections
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_data  # noqa: E402

SYNCS = 5


def early_rate_ratio(path):
    """Signposts per second in the first 10 s after the app's first sample, over the rate in the last 30 s."""
    try:
        run = run_data.Run(path)
        times = sorted(r.num("time") / 1e9 for r in run.table("os-signpost"))
        samples = [r.num("time") / 1e9 for r in run.table("time-profile") if run.is_app(r, "process") or run.is_app(r, "thread")]
    except Exception:  # noqa: BLE001 - a killed run may have no tables
        return None
    if not times or not samples:
        return None
    launch, end = min(samples), times[-1]
    early = sum(1 for t in times if launch <= t < launch + 10) / 10
    late = sum(1 for t in times if end - 30 <= t < end) / 30
    return round(early / late, 3) if late else None


def attempts(roots, scenario):
    out = []
    for root in roots:
        for name in sorted(os.listdir(root)):
            path = os.path.join(root, name)
            info_path = os.path.join(path, "run.json")
            if scenario not in name or not os.path.exists(info_path):
                continue
            info = json.load(open(info_path))
            killed = info.get("xctrace_status") not in (0, "0")
            syncs = info.get("sync_signposts") or 0
            out.append({"run": name, "xctrace_status": info.get("xctrace_status"), "syncs": syncs,
                        "affected": killed or syncs < SYNCS, "killed": killed,
                        "early_rate_ratio": early_rate_ratio(path)})
    return out


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--on", nargs="+", required=True)
    parser.add_argument("--off", nargs="+", required=True)
    parser.add_argument("--scenario", default="tour-steady-noreplay")
    args = parser.parse_args()
    summary = collections.OrderedDict()
    for arm, roots in (("on", args.on), ("off", args.off)):
        runs = attempts(roots, args.scenario)
        ratios = sorted(r["early_rate_ratio"] for r in runs if r["early_rate_ratio"] is not None)
        summary[arm] = {"attempts": len(runs), "affected": sum(r["affected"] for r in runs),
                        "xctrace_killed": sum(r["killed"] for r in runs),
                        "syncs_lost": sum(1 for r in runs if not r["killed"] and r["syncs"] < SYNCS),
                        "early_rate_ratio_p50": ratios[len(ratios) // 2] if ratios else None, "runs": runs}
    summary["rule_13"] = summary["on"]["affected"] <= summary["off"]["affected"]
    print(json.dumps(summary, indent=1))


if __name__ == "__main__":
    main()
