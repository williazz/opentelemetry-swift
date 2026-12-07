#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Runs one round: every scenario once, in an order shuffled from the round's seed, on one booted
simulator. Appends the order to <out>/schedule.jsonl.

  mac/round.py --round 3 --seed 4803 --out ~/eval/runs [--only hang,cpu] [--measured 0]
"""

import argparse
import json
import os
import random
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
EVAL_DIR = os.path.dirname(HERE)
DEVICE = "iPhone 18 Pro Max"
RUNTIME = os.environ.get("EVAL_RUNTIME", "com.apple.CoreSimulator.SimRuntime.iOS-27-0")
APP = os.path.expanduser(os.environ.get("EVAL_APP", "~/eval/dd2/Build/Products/Release-iphonesimulator/HackerNewsDemo.app"))


def simulator():
    devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))["devices"]
    udid = next(d["udid"] for d in devices[RUNTIME] if d["name"] == DEVICE)
    subprocess.run(["xcrun", "simctl", "boot", udid], capture_output=True)
    subprocess.run(["xcrun", "simctl", "bootstatus", udid, "-b"], capture_output=True, check=True)
    return udid


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--round", type=int, required=True)
    parser.add_argument("--seed", type=int, required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--only")
    parser.add_argument("--measured", type=int, default=1)
    args = parser.parse_args()

    config = json.load(open(os.path.join(EVAL_DIR, "scenarios.json")))
    scenarios = [s["id"] for s in config["scenarios"]]
    if args.only:
        scenarios = [s for s in scenarios if s in args.only.split(",")]
    order = list(scenarios)
    random.Random(args.seed).shuffle(order)
    crash_types = config["crash_types"]
    crash_type = crash_types[args.round % len(crash_types)]

    udid = simulator()
    subprocess.run(["xcrun", "simctl", "install", udid, APP], check=True)
    os.makedirs(args.out, exist_ok=True)
    with open(os.path.join(args.out, "schedule.jsonl"), "a") as f:
        f.write(json.dumps({"round": args.round, "seed": args.seed, "order": order, "crash_type": crash_type,
                            "udid": udid, "measured": args.measured, "started_at": time.time()}) + "\n")
    for position, scenario in enumerate(order, 1):
        seq = "%d.%d" % (args.round, position)
        out = os.path.join(args.out, "r%02d-%02d-%s" % (args.round, position, scenario))
        command = [sys.executable, os.path.join(HERE, "run.py"), "--scenario", scenario, "--round", str(args.round),
                   "--seq", seq, "--seed", str(args.seed * 100 + position), "--udid", udid, "--app", APP,
                   "--out", out, "--measured", str(args.measured)]
        if scenario == "crash":
            command += ["--crash-type", crash_type]
        result = subprocess.run(command)
        print("round %d %s %s exit=%d" % (args.round, seq, scenario, result.returncode), flush=True)


if __name__ == "__main__":
    main()
