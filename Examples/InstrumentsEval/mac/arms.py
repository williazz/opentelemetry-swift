#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Runs rounds of every (arm, scenario) pair in a seeded order on one booted simulator, for
before/after comparisons of SDK builds. An arm is an app build plus an EVAL_SIGNPOST processor.
Each scenario gets the same app seed in every arm of a round, so arms see the same injected events.

  mac/arms.py --rounds 1,2 --arms base=/path/A.app,fix=/path/B.app --processors legacy,modern \
      --scenarios signpost,hang --out ~/eval/arms [--measured 0]

Runs land in <out>/<build>-<processor>/rNN-PP-<scenario>/.
"""

import argparse
import json
import os
import random
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from round import simulator  # noqa: E402


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--rounds", required=True)
    parser.add_argument("--arms", required=True)
    parser.add_argument("--processors", default="legacy")
    parser.add_argument("--scenarios", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--measured", type=int, default=1)
    parser.add_argument("--cells", help="Comma-separated build-processor-scenario cells to run instead of all")
    args = parser.parse_args()

    builds = dict(item.split("=", 1) for item in args.arms.split(","))
    processors = args.processors.split(",")
    scenarios = args.scenarios.split(",")
    udid = simulator()
    os.makedirs(args.out, exist_ok=True)
    for round_number in [int(r) for r in args.rounds.split(",")]:
        runs = [(b, p, s) for b in builds for p in processors for s in scenarios]
        if args.cells:
            runs = [r for r in runs if "-".join(r) in args.cells.split(",")]
        random.Random(round_number).shuffle(runs)
        with open(os.path.join(args.out, "schedule.jsonl"), "a") as f:
            f.write(json.dumps({"round": round_number, "order": runs, "udid": udid, "measured": args.measured,
                                "builds": builds, "started_at": time.time()}) + "\n")
        installed = None
        for position, (build, processor, scenario) in enumerate(runs, 1):
            app = builds[build]
            if installed != app:
                subprocess.run(["xcrun", "simctl", "terminate", udid, "io.opentelemetry.HackerNewsDemo"],
                               capture_output=True)
                subprocess.run(["xcrun", "simctl", "install", udid, app], check=True)
                installed = app
            out = os.path.join(args.out, "%s-%s" % (build, processor), "r%02d-%02d-%s" % (round_number, position, scenario))
            seed = round_number * 1000 + scenarios.index(scenario)
            command = [sys.executable, os.path.join(HERE, "run.py"), "--scenario", scenario, "--round", str(round_number),
                       "--seq", "%d.%d" % (round_number, position), "--seed", str(seed), "--udid", udid, "--app", app,
                       "--out", out, "--measured", str(args.measured)]
            result = subprocess.run(command, env=dict(os.environ, EVAL_SIGNPOST=processor))
            print("round %d %d/%d %s-%s %s exit=%d" % (round_number, position, len(runs), build, processor, scenario,
                                                        result.returncode), flush=True)
            if scenario == "launch-cold":
                installed = None


if __name__ == "__main__":
    main()
