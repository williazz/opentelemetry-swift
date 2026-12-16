#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Scores the `oslog` scenario: OSLogInstrumentation's log records against the `os_log` instrument's
`os-log` table, which records every unified log entry the app process wrote.

  score/oslog.py <runs dir>... [--out oslog.json]

Every error and fault row of the app process is truth. A row pairs with the record of the same subsystem and
category whose timestamp is nearest, within 50 ms, on the log's own clock: the record time minus the run's log-clock
skew (`oslog clock` marks, `OSLogEntry.date` minus `Date()`). Without a skew mark the run pairs on the wall clock.
Thesis: oslog-thesis-v2.md (v1: oslog-thesis.md).
"""

import argparse
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_data  # noqa: E402
import stats  # noqa: E402

SCOPE = "io.opentelemetry.oslog"
EVAL_LOG = "io.opentelemetry.instruments-eval.log"
EXPORTED = {"Error": 17, "Fault": 19}
MATCH_S = 0.05
SKEW_GATE_MS = 5


def unpadded(message):
    """xctrace 16 pads each interpolated argument in the `os-log` message column with spaces."""
    return re.sub(r" +", " ", re.sub(r"= +", "=", message)).strip()


def severity(record):
    value = record.get("severity_number")
    names = {"SEVERITY_NUMBER_ERROR": 17, "SEVERITY_NUMBER_ERROR3": 19}
    return names.get(value, value if isinstance(value, int) else int(value or 0))


def score_run(run_dir):
    run = run_data.Run(run_dir)
    out = {"run": run.id, "target": run.info.get("target"), "aligned": run.aligned}
    if not run.aligned:
        return out
    rows = [r for r in run.table("os-log") if run.is_app(r) and r.text("message-type") in EXPORTED]
    truth = sorted({(r.num("time") / 1e9, r.text("subsystem") or "", r.text("category") or "", r.text("message-type"),
                     r.text("message") or "") for r in rows})
    records = [r for r in run.logs if r["scope"] == SCOPE]
    probes = [int(m.split("skew_us=")[1].split()[0]) / 1e6 for _, m in run.marks()
              if m.startswith("oslog clock probe=") and "skew_us=" in m]
    skew = sum(probes) / len(probes) if probes else None
    used = set()
    pairs = []
    for t, subsystem, category, kind, message in truth:
        best = None
        for k, record in enumerate(records):
            if k in used:
                continue
            a = record["attributes"]
            if (a.get("ios.log.subsystem") or "") != subsystem or (a.get("ios.log.category") or "") != category:
                continue
            dt = run.t(record["time_ns"]) - (skew or 0) - t
            if abs(dt) <= MATCH_S and (best is None or abs(dt) < abs(best[0])):
                best = (dt, k)
        if best is None:
            pairs.append({"t": t, "subsystem": subsystem, "kind": kind, "message": message, "matched": False})
            continue
        dt, k = best
        used.add(k)
        record = records[k]
        pairs.append({"t": t, "subsystem": subsystem, "kind": kind, "message": message, "matched": True,
                      "err_ms": dt * 1000, "wall_err_ms": (run.t(record["time_ns"]) - t) * 1000, "body": record["body"], "severity_ok": severity(record) == EXPORTED[kind],
                      "latency_s": (record["observed_ns"] - record["time_ns"]) / 1e9})
    eval_pairs = [p for p in pairs if p["subsystem"] == EVAL_LOG]
    steady = [p for p in eval_pairs if "phase=steady" in p["message"]]
    last = max((run.t(r["time_ns"]) for r in records), default=0)
    covered = [p for p in pairs if p["t"] <= last + 1e-6]
    dropped = sum(int(r["attributes"].get("ios.log.dropped") or 0) for r in records)
    start, end = run.window()
    record_bytes = sum(len(json.dumps({"body": r["body"], "attributes": r["attributes"], "time": r["time_ns"],
                                       "observed": r["observed_ns"], "severity": r["severity_number"]}))
                       for r in records)
    below = [r for r in records if r["attributes"].get("ios.log.subsystem") == EVAL_LOG and severity(r) < 17]
    out.update({
        "skew_ms": round(skew * 1000, 3) if skew is not None else None,
        "skew_probes_ms": [round(p * 1000, 3) for p in probes],
        "truth_rows": len(truth), "records": len(records),
        "record_json_bytes_per_min": round(record_bytes / max(end - start, 1) * 60),
        "steady_truth": len(steady), "steady_matched": sum(p["matched"] for p in steady),
        "false_positives": len(records) - len(used),
        "below_level": len(below),
        "severity_wrong": sum(1 for p in pairs if p["matched"] and not p["severity_ok"]),
        "covered_truth": len(covered), "covered_matched": sum(p["matched"] for p in covered), "dropped_reported": dropped,
        "body_mismatch": sum(1 for p in eval_pairs if p["matched"] and
                             re.sub(r"secret=\S+", "secret=", p["body"]) != re.sub(r"secret=\S+", "secret=", unpadded(p["message"]))),
        "canary_in_body": sum(1 for r in records if "CANARY" in (r["body"] or "")),
        "private_redacted": sum(1 for p in steady if p["matched"] and "secret=<private>" in p["body"]),
        "err_ms": [round(p["err_ms"], 3) for p in pairs if p["matched"]],
        "wall_err_ms": [round(p["wall_err_ms"], 3) for p in pairs if p["matched"]],
        "latency_s": [round(p["latency_s"], 3) for p in pairs if p["matched"]],
    })
    return out


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("runs", nargs="+")
    parser.add_argument("--out")
    args = parser.parse_args()
    runs = []
    for root in args.runs:
        for name in sorted(os.listdir(root)):
            path = os.path.join(root, name)
            if name.endswith("-oslog") and os.path.exists(os.path.join(path, "run.json")):
                runs.append(score_run(path))
    scored = [r for r in runs if r.get("aligned")]
    errors = [abs(e) for r in scored if r["skew_ms"] is not None for e in r["err_ms"]]
    gated = [r for r in scored if r["skew_ms"] is not None and abs(r["skew_ms"]) <= SKEW_GATE_MS]
    wall_gated = [abs(e) for r in gated for e in r["wall_err_ms"]]
    wall_all = [abs(e) for r in scored for e in r["wall_err_ms"]]
    latencies = [x for r in scored for x in r["latency_s"]]
    summary = {
        "runs": len(runs), "aligned": len(scored),
        "steady_recall": (sum(r["steady_matched"] for r in scored), sum(r["steady_truth"] for r in scored)),
        "conservation": [(r["run"], r["covered_matched"] + r["dropped_reported"], r["covered_truth"]) for r in scored],
        "false_positives": sum(r["false_positives"] for r in scored),
        "below_level": sum(r["below_level"] for r in scored),
        "severity_wrong": sum(r["severity_wrong"] for r in scored),
        "body_mismatch": sum(r["body_mismatch"] for r in scored),
        "canary_in_body": sum(r["canary_in_body"] for r in scored),
        "private_redacted": sum(r["private_redacted"] for r in scored),
        "skew_ms": [(r["run"], r["skew_ms"], r["skew_probes_ms"]) for r in scored],
        "no_skew_probe": [r["run"] for r in scored if r["skew_ms"] is None],
        "entry_clock_abs_err_ms_p50": stats.percentile(errors, 0.5) if errors else None,
        "entry_clock_abs_err_ms_p95": stats.percentile(errors, 0.95) if errors else None,
        "entry_clock_abs_err_ms_max": max(errors) if errors else None,
        "wall_clock_gated_runs": len(gated),
        "wall_clock_gated_abs_err_ms_p95": stats.percentile(wall_gated, 0.95) if wall_gated else None,
        "wall_clock_gated_abs_err_ms_max": max(wall_gated) if wall_gated else None,
        "wall_clock_all_abs_err_ms_p95": stats.percentile(wall_all, 0.95) if wall_all else None,
        "wall_clock_all_abs_err_ms_max": max(wall_all) if wall_all else None,
        "latency_s_p50": stats.percentile(latencies, 0.5) if latencies else None,
        "latency_s_max": max(latencies) if latencies else None,
        "record_json_bytes_per_min_max": max((r["record_json_bytes_per_min"] for r in scored), default=None),
    }
    result = {"summary": summary, "runs": runs}
    text = json.dumps(result, indent=1)
    if args.out:
        open(args.out, "w").write(text)
    print(json.dumps(summary, indent=1))


if __name__ == "__main__":
    main()
