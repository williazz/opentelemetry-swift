# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Scores Vitals' memory signals against Instruments: `device.memory.pressure` events against the injected
memory warnings and pressure changes, `process.paging.faults` against Virtual Memory Trace, the heap metrics
against Allocations, and the size metrics against VM Tracker.

    python3 score/memory.py <run dir>... --out <dir>

Writes `memory-pairs.csv` (one row per scored comparison) and prints a summary per metric."""

import argparse
import csv
import glob
import gzip
import re
import json
import os
import statistics
import sys
import xml.etree.ElementTree as ET

sys.path.insert(0, os.path.dirname(__file__))
import otlp  # noqa: E402
from run_data import Run  # noqa: E402

PRESSURE_EVENT = "device.memory.pressure"
PAIR_WINDOW_S = 1.0
EDGE_GUARD_S = 1.0


def metric_points(run_dir):
    """Every number data point of every metric: (name, attributes, time_ns, value)."""
    out = []
    for batch in otlp._lines(os.path.join(run_dir, "otlp-metrics.jsonl")):
        for resource_metrics in batch.get("resourceMetrics", []):
            for scope_metrics in resource_metrics.get("scopeMetrics", []):
                for metric in scope_metrics.get("metrics", []):
                    body = metric.get("sum") or metric.get("gauge") or {}
                    for point in body.get("dataPoints", []):
                        value = point.get("asInt", point.get("asDouble"))
                        out.append((metric["name"], otlp._attributes(point.get("attributes")),
                                    int(point.get("timeUnixNano", 0)), float(value) if value is not None else None))
    seen, unique = set(), []
    for item in sorted(out, key=lambda p: p[2]):
        key = (item[0], json.dumps(item[1], sort_keys=True), item[2])
        if key not in seen:
            seen.add(key)
            unique.append(item)
    return unique


def series(points, name, **attributes):
    return [(t, v) for n, a, t, v in points if n == name and all(a.get(k) == x for k, x in attributes.items())]


def recording_duration_s(run_dir):
    """The recording's length on the trace's time base, from the TOC summary; xctrace stops every instrument there,
    while the app keeps exporting until it is killed."""
    path = os.path.join(run_dir, "toc.xml")
    if not os.path.exists(path):
        return None
    match = re.search(r"<summary>.*?<duration>([0-9.]+)</duration>", open(path).read(), re.S)
    return float(match.group(1)) if match else None


def detail_rows(run_dir, track, detail):
    path = os.path.join(run_dir, "tables", ("detail-%s-%s.xml.gz" % (track, detail)).replace(" ", "_"))
    if not os.path.exists(path):
        return None
    with gzip.open(path) as f:
        xml = re.sub(rb"(\s[\w-]+)%=", rb"\1pct=", f.read())
    return [row.attrib for row in ET.fromstring(xml).iter("row")]


def score_pressure(run, rows):
    """Each injected memory warning paired with the nearest `memory_warning` event within a second."""
    events = [(run.t(l["time_ns"]), l["attributes"]) for l in run.otel_logs(PRESSURE_EVENT)]
    truths = [(start, "memory_warning", "warning") for start, _, f in run.truths() if f.get("kind") == "mem-warning"]
    used = set()
    for time, source, level in sorted(truths):
        candidates = [(abs(t - time), i) for i, (t, a) in enumerate(events)
                      if i not in used and a.get("device.memory.pressure.source") == source and abs(t - time) <= PAIR_WINDOW_S]
        if candidates:
            _, i = min(candidates)
            used.add(i)
            t, a = events[i]
            rows.append(dict(run=run.id, signal="pressure", metric="detected", step=source, truth=1, otel=1,
                             error=(t - time) * 1000, level_match=int(a.get("device.memory.pressure.level") == level)))
        else:
            rows.append(dict(run=run.id, signal="pressure", metric="detected", step=source, truth=1, otel=0))
    # Dispatch's system pressure level has no independent truth on the simulator or the phones, so its
    # events are counted, not scored.
    for i, (t, a) in enumerate(events):
        if i not in used:
            source = a.get("device.memory.pressure.source")
            rows.append(dict(run=run.id, signal="pressure", metric="false_event" if source == "memory_warning"
                             else "reported_event", step="%s/%s" % (source, a.get("device.memory.pressure.level")),
                             truth=0, otel=1))


def score_faults(run, points, rows):
    """Faults the metric says happened between consecutive exports, against Virtual Memory Trace's rows for the app
    between the same two times."""
    minor = dict(series(points, "process.paging.faults", **{"system.paging.fault.type": "minor"}))
    major = dict(series(points, "process.paging.faults", **{"system.paging.fault.type": "major"}))
    times = sorted(set(minor) & set(major))
    faults = sorted(r.num("start") / 1e9 for r in run.table("virtual-memory") if run.is_app(r))
    if not faults or len(times) < 2:
        return
    first_fault = faults[0]
    recorded_s = recording_duration_s(run.dir)
    for before, after in zip(times, times[1:]):
        start, end = run.t(before), run.t(after)
        if start < first_fault:
            continue
        if recorded_s is not None and end > recorded_s:
            rows.append(dict(run=run.id, signal="faults", metric="window_faults", step="no_truth", truth=None,
                             otel=(minor[after] + major[after]) - (minor[before] + major[before])))
            continue
        truth = sum(1 for f in faults if start < f <= end)
        otel = (minor[after] + major[after]) - (minor[before] + major[before])
        rows.append(dict(run=run.id, signal="faults", metric="window_faults", step="", truth=truth, otel=otel,
                         error=otel - truth, rel_error=(otel - truth) / truth if truth else None))
    for start, duration, fields in run.truths():
        if fields.get("kind") != "mem-zerofill":
            continue
        pages = int(fields["pages"])
        before = max((t for t in times if run.t(t) <= start), default=None)
        after = min((t for t in times if run.t(t) >= start + duration), default=None)
        if before is None or after is None:
            continue
        otel = minor[after] - minor[before]
        traced = sum(1 for r in run.table("virtual-memory") if run.is_app(r) and r.text("operation") == "Zero Fill"
                     and start <= r.num("start") / 1e9 <= start + duration)
        rows.append(dict(run=run.id, signal="faults", metric="zerofill_minor", step="", truth=pages, otel=otel,
                         error=otel - pages, traced=traced))


def last_before(values, time_ns):
    earlier = [(t, v) for t, v in values if t <= time_ns]
    return earlier[-1] if earlier else None


def score_heap(run, points, rows):
    usage = series(points, "process.memory.heap.usage")
    blocks = series(points, "process.memory.heap.allocations")
    stats = detail_rows(run.dir, "Allocations", "Statistics")
    if stats and usage and blocks:
        heap = next((r for r in stats if r.get("category") == "All Heap Allocations"), None)
        if heap:
            end_ns = run.info["record_ended_ns"]
            for name, values, key in (("heap_bytes_end", usage, "persistent-bytes"),
                                      ("heap_blocks_end", blocks, "count-persistent")):
                point = last_before(values, end_ns)
                if point:
                    truth = float(heap[key])
                    rows.append(dict(run=run.id, signal="heap", metric=name, step="", truth=truth, otel=point[1],
                                     error=point[1] - truth, rel_error=(point[1] - truth) / truth))
    marks = {m.split()[0]: dict(p.split("=") for p in m.split()[1:]) for _, m in run.marks() if m.startswith("heap ")}
    allocated = [(s, d) for s, d, f in run.truths() if f.get("kind") == "mem-heap"]
    if marks.get("heap") and allocated and usage:
        start, duration = allocated[0]
        before = [v for t, v in usage if run.t(t) <= start]
        after = [v for t, v in usage if start + duration <= run.t(t) <= start + duration + 3]
        bblocks = [v for t, v in blocks if run.t(t) <= start]
        ablocks = [v for t, v in blocks if start + duration <= run.t(t) <= start + duration + 3]
        if before and after:
            truth = float(marks["heap"]["bytes"])
            rows.append(dict(run=run.id, signal="heap", metric="heap_bytes_delta", step="", truth=truth,
                             otel=after[0] - before[-1], error=after[0] - before[-1] - truth,
                             rel_error=(after[0] - before[-1] - truth) / truth))
        if bblocks and ablocks:
            truth = float(marks["heap"]["blocks"])
            rows.append(dict(run=run.id, signal="heap", metric="heap_blocks_delta", step="", truth=truth,
                             otel=ablocks[0] - bblocks[-1], error=ablocks[0] - bblocks[-1] - truth,
                             rel_error=(ablocks[0] - bblocks[-1] - truth) / truth))


def score_regions(run, points, rows):
    regions = detail_rows(run.dir, "VM Tracker", "Regions Map")
    if not regions:
        return
    end_ns = run.info["record_ended_ns"]
    totals = {key: sum(int(r.get(key, 0) or 0) for r in regions)
              for key in ("resident-size", "dirty-size", "swapped-size", "virtual-size")}
    for name, metric, truth in (
            ("footprint_vs_dirty_plus_swapped", "process.memory.usage", totals["dirty-size"] + totals["swapped-size"]),
            ("resident_vs_resident", "process.memory.resident", totals["resident-size"]),
            ("compressed_vs_swapped", "process.memory.compressed", totals["swapped-size"]),
            ("virtual_vs_virtual", "process.memory.virtual", totals["virtual-size"])):
        point = last_before(series(points, metric), end_ns)
        if point:
            rows.append(dict(run=run.id, signal="regions", metric=name, step="", truth=truth, otel=point[1],
                             error=point[1] - truth, rel_error=(point[1] - truth) / truth if truth else None))


def score_footprint(run, points, rows):
    """`process.memory.usage` against the nearest phys_footprint sample: `footprint` on the simulator, Activity
    Monitor on a phone."""
    samples = [((f["before_ns"] + f["after_ns"]) / 2, f["bytes"]) for f in run.footprint if f.get("bytes")]
    if not samples:
        return
    edges = [edge for start, duration, fields in run.truths() if fields.get("kind", "").startswith("mem-")
             for edge in (start, start + duration)]
    for time_ns, value in series(points, "process.memory.usage"):
        nearest = min(samples, key=lambda s: abs(s[0] - time_ns))
        if abs(nearest[0] - time_ns) <= 1e9:
            first, last = sorted((run.t(time_ns), run.t(nearest[0])))
            straddles = any(first - EDGE_GUARD_S <= edge <= last + EDGE_GUARD_S for edge in edges)
            rows.append(dict(run=run.id, signal="footprint", metric="usage_vs_footprint",
                             step="edge" if straddles else "steady", truth=nearest[1],
                             otel=value, error=value - nearest[1], rel_error=(value - nearest[1]) / nearest[1]))


END_STATE_METRICS = ("heap_bytes_end", "heap_blocks_end", "virtual_vs_virtual", "compressed_vs_swapped")


def score_end_state_against_median(rows):
    """Each run's end-state reading against the median of every scored run's truth, plus each run's truth against
    that median. Score one phone per invocation."""
    for metric in END_STATE_METRICS:
        ends = [r for r in rows if r["metric"] == metric]
        if not ends:
            continue
        median = statistics.median(r["truth"] for r in ends)
        for r in ends:
            for name, value in ((metric + "_vs_median_truth", r["otel"]), (metric + "_truth_vs_median", r["truth"])):
                rows.append(dict(run=r["run"], signal=r["signal"], metric=name, step="", truth=median, otel=value,
                                 error=value - median, rel_error=(value - median) / median if median else None))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("runs", nargs="+")
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    directories = []
    for path in args.runs:
        directories += [path] if os.path.exists(os.path.join(path, "run.json")) else \
            sorted(os.path.dirname(p) for p in glob.glob(os.path.join(path, "*", "run.json")))
    rows = []
    for directory in directories:
        run = Run(directory)
        if not run.aligned or run.info.get("failed"):
            rows.append(dict(run=run.id, signal="run", metric="failed", step=run.info.get("failed", "unaligned")))
            continue
        points = metric_points(directory)
        score_pressure(run, rows)
        score_faults(run, points, rows)
        score_heap(run, points, rows)
        score_regions(run, points, rows)
        score_footprint(run, points, rows)
    score_end_state_against_median(rows)
    os.makedirs(args.out, exist_ok=True)
    fields = ["run", "signal", "metric", "step", "truth", "otel", "error", "rel_error", "level_match", "traced"]
    with open(os.path.join(args.out, "memory-pairs.csv"), "w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)
    groups = {}
    for row in rows:
        groups.setdefault((row["signal"], row["metric"], row.get("step") or ""), []).append(row)
    for (signal, metric, step), items in sorted(groups.items()):
        line = "%-8s %-32s %-15s n=%-4d runs=%d" % (signal, metric, step, len(items), len({i["run"] for i in items}))
        if metric in ("detected", "false_event", "reported_event"):
            line += " otel=%d/%d" % (sum(i.get("otel") or 0 for i in items), len(items))
        errors = [i["error"] for i in items if i.get("error") is not None]
        relative = [i["rel_error"] for i in items if i.get("rel_error") is not None]
        if errors:
            line += " err p50=%.3f min=%.3f max=%.3f" % (statistics.median(errors), min(errors), max(errors))
        if relative:
            line += " rel p50=%.4f max|.|=%.4f" % (statistics.median(relative), max(abs(r) for r in relative))
            line += " within 1%%=%d/%d 3%%=%d/%d" % (sum(abs(r) <= 0.01 for r in relative), len(relative),
                                                    sum(abs(r) <= 0.03 for r in relative), len(relative))
        print(line)


if __name__ == "__main__":
    main()
