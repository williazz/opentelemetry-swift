#!/usr/bin/env python3
"""Runs a measured batch: arms interleaved in an order shuffled with a logged seed.

    python3 batch.py --build-version-id <id> --endpoint https://<tunnel> --out runs/ \
        --cell replay=10 --cell off=10 --cell private=6 --seed 47768 --workers 2

Writes runs/schedule.json first, then appends each run's outcome to runs/batch.jsonl. A failed run
is retried once under a new run id; both attempts stay in the log. --resume keeps schedule.json and
runs only plan entries with no successful attempt in batch.jsonl, under a new run id.
"""
import argparse
import json
import os
import random
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--build-version-id", required=True)
    p.add_argument("--endpoint", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--cell", action="append", required=True, help="ARM=N")
    p.add_argument("--seed", type=int, required=True)
    p.add_argument("--workers", type=int, default=1)
    p.add_argument("--prefix", default="m")
    p.add_argument("--resume", action="store_true")
    a = p.parse_args()

    order = [arm for cell in a.cell for arm in [cell.split("=")[0]] * int(cell.split("=")[1])]
    random.Random(a.seed).shuffle(order)
    plan = [{"run_id": f"{a.prefix}{i + 1:02d}", "arm": arm} for i, arm in enumerate(order)]
    os.makedirs(a.out, exist_ok=True)
    log_path = os.path.join(a.out, "batch.jsonl")
    if a.resume:
        assert json.load(open(os.path.join(a.out, "schedule.json")))["plan"] == plan, "plan differs from schedule.json"
        done = {json.loads(line)["run_id"].rstrip("r") for line in open(log_path) if json.loads(line)["exit"] == 0}
        plan = [dict(item, run_id=item["run_id"] + "r") for item in plan if item["run_id"] not in done]
    else:
        json.dump({"seed": a.seed, "workers": a.workers, "build_version_id": a.build_version_id, "plan": plan},
                  open(os.path.join(a.out, "schedule.json"), "w"), indent=1)
    log = open(log_path, "a")

    def attempt(run_id, arm):
        t0 = time.time()
        proc = subprocess.run([sys.executable, os.path.join(HERE, "run.py"), "--build-version-id", a.build_version_id,
                               "--endpoint", a.endpoint, "--arm", arm, "--run-id", run_id, "--out", a.out],
                              capture_output=True, text=True, timeout=1800)
        row = {"run_id": run_id, "arm": arm, "exit": proc.returncode, "seconds": round(time.time() - t0),
               "error": proc.stderr.strip()[-300:] if proc.returncode else None}
        log.write(json.dumps(row) + "\n")
        log.flush()
        print(json.dumps(row), flush=True)
        return proc.returncode == 0

    def one(item):
        if not attempt(item["run_id"], item["arm"]) and not a.resume:
            attempt(item["run_id"] + "r", item["arm"])

    with ThreadPoolExecutor(a.workers) as pool:
        list(pool.map(one, plan))


if __name__ == "__main__":
    main()
