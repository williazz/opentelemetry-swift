#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Runs scenarios for two builds of the app, interleaved: each round runs every (arm, scenario)
pair once, in an order shuffled from the round's seed, reinstalling the arm's app before each run.

  mac/ab.py --udid <sim> --rounds 1-10 --seed 48944 --out ~/eval/net \\
      --arm before=<app>:netflap --arm after=<app>:netflap,netcost

Writes <out>/<arm>/r<round>-<position>-<scenario>/ per run and appends the order to <out>/schedule.jsonl.
"""

import argparse
import json
import os
import random
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--udid", required=True)
    parser.add_argument("--rounds", required=True, help="first-last")
    parser.add_argument("--seed", type=int, required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--arm", action="append", required=True, help="label=<app>:<scenario,...>")
    parser.add_argument("--measured", type=int, default=1)
    args = parser.parse_args()

    arms = {}
    for arm in args.arm:
        label, rest = arm.split("=", 1)
        app, scenarios = rest.rsplit(":", 1)
        arms[label] = (os.path.expanduser(app), scenarios.split(","))
    first, last = (int(x) for x in args.rounds.split("-"))
    os.makedirs(args.out, exist_ok=True)
    for round_number in range(first, last + 1):
        pairs = [(label, scenario) for label, (_, scenarios) in arms.items() for scenario in scenarios]
        random.Random(args.seed + round_number).shuffle(pairs)
        with open(os.path.join(args.out, "schedule.jsonl"), "a") as f:
            f.write(json.dumps({"round": round_number, "order": pairs, "started_at": time.time()}) + "\n")
        for position, (label, scenario) in enumerate(pairs, 1):
            app = arms[label][0]
            subprocess.run(["xcrun", "simctl", "terminate", args.udid, "io.opentelemetry.HackerNewsDemo"], capture_output=True)
            subprocess.run(["xcrun", "simctl", "install", args.udid, app], check=True)
            out = os.path.join(args.out, label, "r%02d-%02d-%s" % (round_number, position, scenario))
            command = [sys.executable, os.path.join(HERE, "run.py"), "--scenario", scenario, "--round", str(round_number),
                       "--seq", "%d.%d" % (round_number, position), "--seed", str(args.seed * 100 + round_number),
                       "--udid", args.udid, "--app", app, "--out", out, "--measured", str(args.measured)]
            result = subprocess.run(command)
            print("round %d %d %s %s exit=%d" % (round_number, position, label, scenario, result.returncode), flush=True)


if __name__ == "__main__":
    main()
