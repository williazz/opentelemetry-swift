#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Turns pairs.csv, metrics.csv and runs.csv into detection.csv, master.csv and effects.csv.

  score/analyze.py <score dir> [--measured 1]
"""

import argparse
import csv
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import stats  # noqa: E402

# (signal, error column, grouping column or None, label)
ERRORS = [
    ("hang", "start_err_ms", None, "hang start error (ms)"),
    ("hang", "end_err_ms", None, "hang end error (ms)"),
    ("hang", "dur_err_ms", None, "hang duration error (ms)"),
    ("anr", "o_latency_ms", None, "ANR report latency after block start (ms)"),
    ("anr", "o_time_err_ms", None, "ANR timestamp error (ms)"),
    ("http", "start_lead_ms", None, "span start before server receive (ms)"),
    ("http", "end_lag_ms", None, "span end after server send (ms)"),
    ("signpost", "start_err_ms", "kind", "signpost begin error (ms)"),
    ("signpost", "end_err_ms", "kind", "signpost end error (ms)"),
    ("signpost", "dur_err_ms", "kind", "signpost duration error (ms)"),
    ("launch", "start_err_ms", "scenario", "launch start error (ms)"),
    ("launch", "end_err_ms", "scenario", "launch end error (ms)"),
    ("launch", "dur_err_ms", "scenario", "launch duration error (ms)"),
    ("resume", "start_err_ms", None, "resume start error (ms)"),
    ("resume", "end_err_ms", None, "resume end error (ms)"),
    ("resume", "dur_err_ms", None, "resume duration error (ms)"),
    ("navigation", "ttfd_end_err_ms", None, "first-draw end error vs first commit (ms)"),
    ("navigation", "o_nav_lag_ms", None, "navigation event lag after the step (ms)"),
    ("cpu", "err_cores", "threads", "CPU error (cores)"),
    ("cpu", "best_lag_ms", "threads", "CPU reading staleness (ms)"),
    ("memory", "err_mb", "step", "memory error (MB)"),
    ("memory", "err_rel", "step", "memory relative error"),
    ("crash", "time_err_ms", None, "crash timestamp error (ms)"),
    ("otlp-retry", "gap1_s", "mode", "first retry gap (s)"),
    ("otlp-retry", "gap2_s", "mode", "second retry gap (s)"),
]
DETECTION = ["hang", "http", "signpost", "launch", "resume", "crash"]
OVERHEAD_ARMS = ("on", "noreplay", "off")
OVERHEAD_SCENARIOS = ("tour-on", "tour-noreplay", "tour-off", "tour-steady-noreplay")


def read(path):
    with open(path) as f:
        return list(csv.DictReader(f))


def write(path, rows):
    keys = []
    for row in rows:
        keys += [k for k in row if k not in keys]
    with open(path, "w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=keys)
        writer.writeheader()
        writer.writerows(rows)


def number(value):
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def signpost_kind(row):
    if row.get("retimed") == "True":
        return "explicit start and end time"
    if row.get("backdated") == "True":
        return "explicit start time"
    if row.get("concurrent") == "True":
        return "concurrent"
    return "sequential"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("directory")
    parser.add_argument("--measured", default="1")
    args = parser.parse_args()
    runs = {r["run_id"]: r for r in read(os.path.join(args.directory, "runs.csv"))}
    ok = {k for k, r in runs.items() if r.get("ok") == "1" and r.get("measured") == args.measured}
    pairs = [p for p in read(os.path.join(args.directory, "pairs.csv")) if p["run_id"] in ok]
    metrics = [m for m in read(os.path.join(args.directory, "metrics.csv")) if m["run_id"] in ok]
    for p in pairs:
        if p["signal"] == "signpost":
            p["kind"] = signpost_kind(p)

    detection = []
    for signal in DETECTION:
        scenarios = sorted({p["scenario"] for p in pairs if p["signal"] == signal})
        for scenario in scenarios + ["all"]:
            cell = [p for p in pairs if p["signal"] == signal and (scenario == "all" or p["scenario"] == scenario)]
            tp = sum(p.get("outcome") == "TP" for p in cell)
            fn = sum(p.get("outcome") in ("FN",) for p in cell)
            fp = sum(p.get("outcome") == "FP" for p in cell)
            r_lo, r_hi = stats.wilson(tp, tp + fn)
            p_lo, p_hi = stats.wilson(tp, tp + fp)
            detection.append({"signal": signal, "scenario": scenario, "runs": len({p["run_id"] for p in cell}),
                              "tp": tp, "fn": fn, "fp": fp,
                              "recall": round(tp / (tp + fn), 4) if tp + fn else None,
                              "recall_low": r_lo and round(r_lo, 4), "recall_high": r_hi and round(r_hi, 4),
                              "precision": round(tp / (tp + fp), 4) if tp + fp else None,
                              "precision_low": p_lo and round(p_lo, 4), "precision_high": p_hi and round(p_hi, 4)})
    # Injected hangs by designed duration, for both tools.
    for ms in sorted({p["injected_ms"] for p in pairs if p["signal"] == "hang-injected"}, key=float):
        cell = [p for p in pairs if p["signal"] == "hang-injected" and p["injected_ms"] == ms]
        for tool, column in (("xctrace", "x_detected"), ("otel", "o_detected")):
            k = sum(p[column] == "True" for p in cell)
            lo, hi = stats.wilson(k, len(cell))
            detection.append({"signal": "hang-injected", "scenario": "%s ms" % ms, "tool": tool, "tp": k,
                              "fn": len(cell) - k, "recall": round(k / len(cell), 4),
                              "recall_low": round(lo, 4), "recall_high": round(hi, 4), "runs": len(cell)})
    write(os.path.join(args.directory, "detection.csv"), detection)

    master = []
    for signal, column, group, label in ERRORS:
        cell_pairs = [p for p in pairs if p["signal"] == signal and p.get("outcome") in (None, "", "TP")]
        groups = sorted({p.get(group) or "" for p in cell_pairs}) if group else [""]
        for g in groups:
            values = [number(p.get(column)) for p in cell_pairs if not group or (p.get(group) or "") == g]
            values = [v for v in values if v is not None]
            if not values:
                continue
            s = stats.summary(values)
            master.append({"signal": signal, "metric": column, "label": label, "group": g,
                           "runs": len({p["run_id"] for p in cell_pairs if not group or (p.get(group) or "") == g}),
                           **{k: (round(v, 4) if isinstance(v, float) else v) for k, v in s.items()}})

    effects = []
    overhead = [m for m in metrics if m["signal"] == "overhead" and m["scenario"] in OVERHEAD_SCENARIOS]
    for name in sorted({m["metric"] for m in overhead}):
        by_arm = {arm: [number(m["value"]) for m in overhead if m["metric"] == name and m["arm"] == arm and number(m["value"]) is not None]
                  for arm in OVERHEAD_ARMS}
        for arm, values in by_arm.items():
            if values:
                s = stats.summary(values)
                master.append({"signal": "overhead", "metric": name, "label": name, "group": arm, "runs": len(values),
                               **{k: (round(v, 5) if isinstance(v, float) else v) for k, v in s.items()}})
        for arm in ("on", "noreplay"):
            if by_arm[arm] and by_arm["off"]:
                lo, hi = stats.bootstrap_median_difference(by_arm[arm], by_arm["off"])
                effects.append({"metric": name, "comparison": "%s - off" % arm,
                                "p50_arm": stats.percentile(by_arm[arm], 0.5), "p50_off": stats.percentile(by_arm["off"], 0.5),
                                "difference": stats.percentile(by_arm[arm], 0.5) - stats.percentile(by_arm["off"], 0.5),
                                "ci_low": lo, "ci_high": hi, "n_arm": len(by_arm[arm]), "n_off": len(by_arm["off"])})
    write(os.path.join(args.directory, "master.csv"), master)
    write(os.path.join(args.directory, "effects.csv"), effects)
    print("detection %d master %d effects %d (runs ok %d)" % (len(detection), len(master), len(effects), len(ok)))


if __name__ == "__main__":
    main()
