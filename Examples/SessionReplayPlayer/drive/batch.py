#!/usr/bin/env python3
"""Runs a measured batch: arms interleaved in an order shuffled with a logged seed.

    python3 batch.py --build-version-id <id> --endpoint https://<tunnel> --out runs/ \
        --cell replay=10 --cell off=10 --cell private=6 --seed 47768 --workers 2

An arm can name its own build, run.py arm and launch settings with --define, so one batch can
interleave builds and capture switches:

    python3 batch.py --endpoint https://<tunnel> --out runs/ --scenario ../eval/apps/x/scenario-x.json \
        --define c0=<c0 build>,replay --define c1=<c1 build>,replay --define off=<c1 build>,off \
        --define c1-noanim=<c1 build>,replay,SESSION_REPLAY_ANIMATIONS=off \
        --cell c0=10 --cell c1=10 --cell off=10 --cell c1-noanim=10 --seed 47770 --workers 2

Writes runs/schedule.json first, then appends each run's outcome to runs/batch.jsonl. A failed run,
including a tour run.py found broken (exit 3: an unreached step or a server error), is retried once
under a new run id; both attempts stay in the log. --resume keeps schedule.json and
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
    p.add_argument("--build-version-id", help="build for arms without a --define")
    p.add_argument("--define", action="append", default=[], help="ARM=BUILD_ID,RUN_ARM[,KEY=VALUE...]")
    p.add_argument("--scenario", help="scenario file passed to run.py")
    p.add_argument("--endpoint", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--cell", action="append", required=True, help="ARM=N")
    p.add_argument("--seed", type=int, required=True)
    p.add_argument("--workers", type=int, default=1)
    p.add_argument("--prefix", default="m")
    p.add_argument("--resume", action="store_true")
    a = p.parse_args()

    defines = {}
    for spec in a.define:
        name, value = spec.split("=", 1)
        build, run_arm, *env = value.split(",")
        defines[name] = {"build_version_id": build, "run_arm": run_arm, "launch_env": env}
    for cell in a.cell:
        name = cell.split("=")[0]
        if name not in defines:
            assert a.build_version_id, f"arm {name} needs --define or --build-version-id"
            defines[name] = {"build_version_id": a.build_version_id, "run_arm": name, "launch_env": []}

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
        json.dump({"seed": a.seed, "workers": a.workers, "build_version_id": a.build_version_id, "arms": defines,
                   "scenario": a.scenario, "plan": plan},
                  open(os.path.join(a.out, "schedule.json"), "w"), indent=1)
    log = open(log_path, "a")

    def attempt(run_id, arm):
        t0 = time.time()
        spec = defines[arm]
        cmd = [sys.executable, os.path.join(HERE, "run.py"), "--build-version-id", spec["build_version_id"],
               "--endpoint", a.endpoint, "--arm", spec["run_arm"], "--label", arm, "--run-id", run_id, "--out", a.out]
        cmd += [arg for env in spec["launch_env"] for arg in ("--launch-env", env)]
        if a.scenario:
            cmd += ["--scenario", a.scenario]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=1800)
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
