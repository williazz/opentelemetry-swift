#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Lists the runs that lost a truth table a gated rule needs, which amendment 3 to
theses/agent-launcher.md voids.

  score/lost_tables.py <runs> [<runs> ...]

A table counts only when it is a gated rule's truth for that scenario (TRUTH below) and at least
half of that scenario's runs, across every arm given, exported it. Re-run a void run's round and
scenario in every arm, in place, and report it. Prints one line per void run; exits 1 if any.
"""

import collections
import glob
import json
import os
import sys

SIGNPOSTS = ("os-signpost-interval", "OSSignpostIntervals")
TRUTH = {
    "hang": [SIGNPOSTS, ("potential-hangs",)],
    "nav": [SIGNPOSTS],
    "network": [SIGNPOSTS],
    "launch-cold": [SIGNPOSTS, ("os-signpost",)],
    "tour-on": [SIGNPOSTS, ("potential-hangs",), ("time-profile",), ("sysmon-process",)],
}


def tables(run):
    return {os.path.basename(p).split(".xml")[0] for p in glob.glob(os.path.join(run, "tables", "*.xml.gz"))}


def main():
    runs = collections.defaultdict(list)
    for root in sys.argv[1:]:
        for run in sorted(glob.glob(os.path.join(root, "r*-*"))):
            info = json.load(open(os.path.join(run, "run.json")))
            if not info.get("failed"):
                runs[info["scenario"]].append((run, info.get("round"), tables(run)))
    void = 0
    for scenario, items in sorted(runs.items()):
        needed = [group for group in TRUTH.get(scenario, [])
                  if sum(bool(set(group) & ts) for _, _, ts in items) * 2 >= len(items)]
        for run, round_number, ts in items:
            lost = sorted(group[0] for group in needed if not set(group) & ts)
            if lost:
                void += 1
                print("void %s round %s %s: lost %s" % (scenario, round_number, run, ", ".join(lost)))
    sys.exit(1 if void else 0)


if __name__ == "__main__":
    main()
