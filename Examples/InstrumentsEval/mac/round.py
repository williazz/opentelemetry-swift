#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Runs one round: every scenario once, in an order shuffled from the round's seed, on one booted
simulator or, with --device, on a USB-connected iPhone. Appends the order to <out>/schedule.jsonl.

  mac/round.py --round 3 --seed 4803 --out ~/eval/runs [--only hang,cpu] [--measured 0]
  mac/round.py --device --udid <iPhone> --app <Release-iphoneos/HackerNewsDemo.app> --bundle-id <id> --round 3 ...
"""

import argparse
import hashlib
import json
import os
import random
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
EVAL_DIR = os.path.dirname(HERE)
DEVICE = "iPhone 18 Pro Max"
RUNTIME = os.environ.get("EVAL_RUNTIME", "com.apple.CoreSimulator.SimRuntime.iOS-27-0")
APP = os.path.expanduser(os.environ.get("EVAL_APP", "~/eval/dd2/Build/Products/Release-iphonesimulator/HackerNewsDemo.app"))
BUNDLE_ID = "io.opentelemetry.HackerNewsDemo"


def simulator():
    devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))["devices"]
    udid = next(d["udid"] for d in devices[RUNTIME] if d["name"] == DEVICE)
    subprocess.run(["xcrun", "simctl", "boot", udid], capture_output=True)
    subprocess.run(["xcrun", "simctl", "bootstatus", udid, "-b"], capture_output=True, check=True)
    return udid


def usb_host():
    """The Mac's IPv4 on the iPhone's USB network link (169.254/16), which the app reaches without
    Wi-Fi once Local Network access is allowed; else the Wi-Fi address."""
    addresses = re.findall(r"inet (169\.254\.\d+\.\d+)", subprocess.run(["ifconfig"], capture_output=True, text=True).stdout)
    if addresses:
        return addresses[0]
    return subprocess.run(["ipconfig", "getifaddr", "en0"], capture_output=True, text=True).stdout.strip()


def is_void(out):
    """A run whose trace has no sync signposts never ran its scenario, so the harness voids it."""
    try:
        return json.load(open(os.path.join(out, "run.json"))).get("sync_signposts") == 0
    except (OSError, ValueError):
        return True


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--round", type=int, required=True)
    parser.add_argument("--seed", type=int, required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--only")
    parser.add_argument("--measured", type=int, default=1)
    parser.add_argument("--device", action="store_true", help="run on the USB-connected iPhone --udid")
    parser.add_argument("--udid", help="iPhone UDID (with --device)")
    parser.add_argument("--app", default=APP)
    parser.add_argument("--bundle-id", default=BUNDLE_ID)
    parser.add_argument("--max-failures-in-a-row", type=int, default=2, help="stop the round after this many failed runs")
    parser.add_argument("--rerun-void", type=int, default=0,
                        help="re-run a run the harness voids (no sync signposts) in place up to this many times; "
                             "each earlier attempt is kept as <out>/.void/<run>.attemptN")
    parser.add_argument("--host", help="Mac address the app reaches (with --device; default: the USB link's)")
    args = parser.parse_args()

    config = json.load(open(os.path.join(EVAL_DIR, "scenarios.json")))
    scenarios = [s["id"] for s in config["scenarios"] if (args.device or not s.get("device_only"))
                 and (s.get("round", True) or (args.only and not args.device))]
    if args.only:
        scenarios = [s for s in scenarios if s in args.only.split(",")]
    order = list(scenarios)
    random.Random(args.seed).shuffle(order)
    crash_types = config["crash_types"]
    crash_type = crash_types[args.round % len(crash_types)]

    extra = []
    if args.device:
        udid = args.udid
        host = args.host or usb_host()
        subprocess.run(["xcrun", "devicectl", "device", "install", "app", "--device", udid, args.app],
                       check=True, capture_output=True)
        extra = ["--device", "--host", host, "--bundle-id", args.bundle_id]
        logged_udid = hashlib.sha256(udid.encode()).hexdigest()
    else:
        udid = simulator()
        subprocess.run(["xcrun", "simctl", "install", udid, args.app], check=True)
        logged_udid = udid
    os.makedirs(args.out, exist_ok=True)
    with open(os.path.join(args.out, "schedule.jsonl"), "a") as f:
        f.write(json.dumps({"round": args.round, "seed": args.seed, "order": order, "crash_type": crash_type,
                            "udid": logged_udid, "target": "device" if args.device else "simulator",
                            "measured": args.measured, "started_at": time.time()}) + "\n")
    failed_in_a_row = 0
    for position, scenario in enumerate(order, 1):
        seq = "%d.%d" % (args.round, position)
        out = os.path.join(args.out, "r%02d-%02d-%s" % (args.round, position, scenario))
        command = [sys.executable, os.path.join(HERE, "run.py"), "--scenario", scenario, "--round", str(args.round),
                   "--seq", seq, "--seed", str(args.seed * 100 + position), "--udid", udid, "--app", args.app,
                   "--out", out, "--measured", str(args.measured)] + extra
        if scenario == "crash":
            command += ["--crash-type", crash_type]
        result = subprocess.run(command)
        attempt = 1
        while result.returncode and attempt <= args.rerun_void and is_void(out):
            void_dir = os.path.join(args.out, ".void")
            os.makedirs(void_dir, exist_ok=True)
            os.rename(out, os.path.join(void_dir, "%s.attempt%d" % (os.path.basename(out), attempt)))
            print("round %d %s %s void (no sync), re-running in place" % (args.round, seq, scenario), flush=True)
            attempt += 1
            result = subprocess.run(command)
        print("round %d %s %s exit=%d" % (args.round, seq, scenario, result.returncode), flush=True)
        failed_in_a_row = failed_in_a_row + 1 if result.returncode else 0
        if failed_in_a_row >= args.max_failures_in_a_row:
            sys.exit("round %d stopped: %d runs in a row failed (a locked or disconnected phone?)" % (args.round, failed_in_a_row))


if __name__ == "__main__":
    main()
