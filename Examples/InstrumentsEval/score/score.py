#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Scores every run directory under the given roots into pairs.csv and metrics.csv.

  score/score.py <runs root>... --out <dir>
"""

import argparse
import csv
import glob
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import signals  # noqa: E402
from run_data import Run  # noqa: E402


def write(path, rows):
    keys = []
    for row in rows:
        for key in row:
            if key not in keys:
                keys.append(key)
    with open(path, "w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=keys)
        writer.writeheader()
        writer.writerows(rows)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("roots", nargs="+")
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    os.makedirs(args.out, exist_ok=True)
    pairs, metrics, runs = [], [], []
    for root in args.roots:
        for directory in sorted(glob.glob(os.path.join(root, "*", "run.json"))):
            directory = os.path.dirname(directory)
            try:
                run = Run(directory)
            except Exception as error:  # a run without its files is a failed run, kept in runs.csv
                runs.append({"run_id": os.path.basename(directory), "ok": 0, "failure_reason": "load: %s" % error})
                continue
            toc = open(os.path.join(directory, "toc.xml")).read() if os.path.exists(os.path.join(directory, "toc.xml")) else ""
            failure = None
            if not run.aligned:
                failure = "no sync signposts in trace"
            elif not run.spans and run.info.get("arm") != "off":
                failure = "no OTLP spans reached the collector"
            runs.append({"run_id": run.id, "computer": run.info.get("computer"), "scenario": run.info["scenario"],
                         "arm": run.info.get("arm"), "round": run.info["round"], "seq": run.info["seq"],
                         "seed": run.info["seed"], "measured": run.info.get("measured", 1),
                         "started_ns": run.info["record_started_ns"], "xctrace_status": run.info["xctrace_status"],
                         "sync_count": run.sync_count, "sync_spread_ms": run.sync_spread_ms,
                         "spans": len(run.spans), "logs": len(run.logs), "ok": int(failure is None),
                         "failure_reason": failure or "", "crash_type": run.info.get("crash_type"),
                         "app_sha256": run.info.get("app_sha256"), "host": run.info.get("host")})
            for scorer in signals.SCORERS:
                try:
                    p, m = scorer(run)
                except Exception as error:
                    m, p = [signals.metric(run, scorer.__name__, "scorer_error", str(error)[:200], "text")], []
                pairs += p
                metrics += m
            p, m = signals.resource(run, toc)
            pairs += p
            metrics += m
    write(os.path.join(args.out, "pairs.csv"), pairs)
    write(os.path.join(args.out, "metrics.csv"), metrics)
    write(os.path.join(args.out, "runs.csv"), runs)
    print("runs %d pairs %d metrics %d" % (len(runs), len(pairs), len(metrics)))


if __name__ == "__main__":
    main()
