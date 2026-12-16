#!/usr/bin/env python3
"""Scores theses/metrics-default-view.md: what the app exports with and without a View, before and after the SDK's
default-aggregation fix. Run once per phone:

    defaultview.py --test <test-build runs> --base <base-build runs> --out <dir>

Runs are told apart by scenario: `dv-tour-none` and `dv-tour-all` are tours, the `dv-vm*` and `dv-alloc` runs are the
no-View memory scenarios (their values are scored by memory.py)."""

import argparse
import csv
import glob
import json
import os
import statistics
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import otlp  # noqa: E402

VITALS = ("process.memory.usage", "process.memory.virtual", "process.paging.faults", "process.memory.resident",
          "process.memory.compressed", "process.memory.heap.usage", "process.memory.heap.allocations")
VITALS_SERIES = 8
LAUNCH = {"app.start.duration": "app.start", "app.resume.duration": "app.resume"}
ADVICE = [0.005, 0.01, 0.025, 0.05, 0.075, 0.1, 0.25, 0.5, 0.75, 1, 2.5, 5, 7.5, 10]
LAUNCH_SUM_TOLERANCE_S = 0.001
ESTIMATE_BYTES_PER_MIN = 1700


def run_dirs(paths):
    out = []
    for path in paths:
        out += [path] if os.path.exists(os.path.join(path, "run.json")) else \
            sorted(os.path.dirname(p) for p in glob.glob(os.path.join(path, "*", "run.json")))
    return out


def attribute_key(attributes):
    return tuple(sorted((a["key"], json.dumps(a.get("value"), sort_keys=True)) for a in attributes or []))


def exports(run_dir):
    """Each received /v1/metrics request: [{scope, name, kind, unit, temporality, monotonic, pid, points}]."""
    out = []
    for batch in otlp._lines(os.path.join(run_dir, "otlp-metrics.jsonl")):
        metrics = []
        for resource_metrics in batch.get("resourceMetrics", []):
            resource = {a["key"]: a.get("value", {}) for a in resource_metrics.get("resource", {}).get("attributes", [])}
            pid = resource.get("process.pid", {}).get("intValue")
            for scope_metrics in resource_metrics.get("scopeMetrics", []):
                scope = scope_metrics.get("scope", {}).get("name", "")
                for metric in scope_metrics.get("metrics", []):
                    kind = next(k for k in ("sum", "gauge", "histogram", "exponentialHistogram", "summary") if k in metric)
                    body = metric[kind]
                    metrics.append(dict(scope=scope, name=metric["name"], kind=kind, unit=metric.get("unit", ""),
                                        temporality=body.get("aggregationTemporality"),
                                        monotonic=body.get("isMonotonic"), pid=int(pid) if pid else None,
                                        points=body.get("dataPoints", [])))
        out.append(metrics)
    return out


def shape(metric):
    """Everything an export carries about a metric except its values and timestamps."""
    points = tuple(sorted((attribute_key(p.get("attributes")), tuple(p.get("explicitBounds") or ()))
                          for p in metric["points"]))
    return (metric["scope"], metric["name"], metric["kind"], metric["unit"], metric["temporality"], metric["monotonic"],
            points)


def metric_requests(run_dir):
    path = os.path.join(run_dir, "server.jsonl")
    if not os.path.exists(path):
        return []
    records = [json.loads(line) for line in open(path) if line.strip()]
    return [r for r in records if r.get("kind") == "otlp" and r.get("path", "").endswith("/v1/metrics")
            and 200 <= int(r.get("status") or 0) < 300]


def score_run(run_dir, arm, rows):
    info = json.load(open(os.path.join(run_dir, "run.json")))
    scenario = info.get("scenario", "")
    run_id = os.path.basename(run_dir.rstrip("/"))
    if info.get("failed"):
        rows.append(dict(arm=arm, run=run_id, scenario=scenario, check="failed", value=info["failed"]))
        return
    batches = exports(run_dir)
    requests = metric_requests(run_dir)
    points = sum(len(m["points"]) for b in batches for m in b)
    last = batches[-1] if batches else []
    names = {m["name"] for m in last}
    vitals_series = sum(len(m["points"]) for m in last if m["name"] in VITALS)
    rows.append(dict(arm=arm, run=run_id, scenario=scenario, check="requests", value=len(requests)))
    rows.append(dict(arm=arm, run=run_id, scenario=scenario, check="points", value=points))
    rows.append(dict(arm=arm, run=run_id, scenario=scenario, check="last_export_bytes",
                     value=requests[-1]["bytes"] if requests else 0))
    rows.append(dict(arm=arm, run=run_id, scenario=scenario, check="vitals_complete",
                     value=int(set(VITALS) <= names and vitals_series == VITALS_SERIES)))
    rows.append(dict(arm=arm, run=run_id, scenario=scenario, check="shape",
                     value=json.dumps(sorted(shape(m) for m in last if m["name"] not in LAUNCH))))
    spans = otlp.spans(run_dir)
    for name, span_name in LAUNCH.items():
        metric = next((m for m in last if m["name"] == name), None)
        if metric is None:
            continue
        pid = metric["pid"]
        completed = [s for s in spans if s["name"] == span_name and s["resource"].get("process.pid") == pid
                     and s["attributes"].get(span_name + ".outcome", "completed") != "abandoned"]
        count = sum(int(p.get("count", 0)) for p in metric["points"])
        total = sum(float(p.get("sum", 0)) for p in metric["points"])
        bounds = [list(map(float, p.get("explicitBounds", []))) for p in metric["points"]]
        rows.append(dict(arm=arm, run=run_id, scenario=scenario, check=name + ".count_matches_spans",
                         value=int(count == len(completed)), detail="%d vs %d" % (count, len(completed))))
        error = total - sum((s["end_ns"] - s["start_ns"]) / 1e9 for s in completed)
        rows.append(dict(arm=arm, run=run_id, scenario=scenario, check=name + ".sum_error_s", value=error))
        rows.append(dict(arm=arm, run=run_id, scenario=scenario, check=name + ".bounds_are_advice",
                         value=int(all(b == ADVICE for b in bounds))))


def summarize(rows):
    def values(arm, scenario, check):
        return [r["value"] for r in rows if r["arm"] == arm and r["scenario"] == scenario and r["check"] == check]

    lines = []
    for arm in ("test", "base"):
        for scenario in sorted({r["scenario"] for r in rows if r["arm"] == arm}):
            n = len(values(arm, scenario, "points"))
            failed = len(values(arm, scenario, "failed"))
            lines.append("%-4s %-14s runs=%d failed=%d points p50=%s vitals_complete=%d/%d last_export_bytes p50=%s" % (
                arm, scenario, n, failed, statistics.median(values(arm, scenario, "points")) if n else "-",
                sum(values(arm, scenario, "vitals_complete")), n,
                statistics.median(values(arm, scenario, "last_export_bytes")) if n else "-"))
            for name in LAUNCH:
                matches = values(arm, scenario, name + ".count_matches_spans")
                if matches:
                    errors = values(arm, scenario, name + ".sum_error_s")
                    lines.append("     %-20s count==spans %d/%d, |sum error| max %.6f s (<= %.3f: %d/%d), advice bounds %d/%d" % (
                        name, sum(matches), len(matches), max(abs(e) for e in errors), LAUNCH_SUM_TOLERANCE_S,
                        sum(abs(e) <= LAUNCH_SUM_TOLERANCE_S for e in errors), len(errors),
                        sum(values(arm, scenario, name + ".bounds_are_advice")), len(matches)))
    shapes = {arm: set(values(arm, "dv-tour-all", "shape")) for arm in ("test", "base")}
    if shapes["test"] and shapes["base"]:
        identical = len(shapes["test"] | shapes["base"]) == 1
        lines.append("identity dv-tour-all: %s (%d distinct shapes across %d test and %d base runs, launch histograms excluded)" % (
            "identical" if identical else "DIFFERENT", len(shapes["test"] | shapes["base"]),
            len(values("test", "dv-tour-all", "shape")), len(values("base", "dv-tour-all", "shape"))))
    test, base = values("test", "dv-tour-none", "last_export_bytes"), values("base", "dv-tour-none", "last_export_bytes")
    if test and base:
        delta = statistics.median(test) - statistics.median(base)
        lines.append("payload dv-tour-none: test p50 %d B, base p50 %d B per export; delta %d B/min at 60 s; estimate %d B/min; "
                     "ratio %.2f (pass 0.50-1.50)" % (statistics.median(test), statistics.median(base), delta,
                                                     ESTIMATE_BYTES_PER_MIN, delta / ESTIMATE_BYTES_PER_MIN))
    return lines


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--test", nargs="+", default=[])
    parser.add_argument("--base", nargs="+", default=[])
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    rows = []
    for arm, paths in (("test", args.test), ("base", args.base)):
        for directory in run_dirs(paths):
            score_run(directory, arm, rows)
    os.makedirs(args.out, exist_ok=True)
    with open(os.path.join(args.out, "defaultview-runs.csv"), "w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=["arm", "run", "scenario", "check", "value", "detail"])
        writer.writeheader()
        writer.writerows(rows)
    lines = summarize(rows)
    open(os.path.join(args.out, "defaultview-summary.txt"), "w").write("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
