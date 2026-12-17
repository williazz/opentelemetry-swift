#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Compares the telemetry of the eval's manual arm with its launcher and auto-start arms
(theses/agent-launcher.md): the signal set, the attribute schema, per-run counts, detection
against Instruments, and overhead.

    python3 score/agent_equivalence.py --base manual=<runs>:<score> --arm launcher=<runs>:<score> \
        [--arm autostart=<runs>:<score>] [--out <dir>]

<runs> is a round.py output directory and <score> the score.py output for it.
"""

import argparse
import csv
import collections
import json
import os
import statistics
import sys

sys.path.insert(0, os.path.dirname(__file__))
import otlp  # noqa: E402
import stats  # noqa: E402

# Attribute keys whose presence depends on the moment, not on the pipeline: the network type at
# the instant, a battery reading the simulator may not have, an error only some runs hit.
VOLATILE_KEYS = {"battery.charge", "battery.state", "hw.battery.charge", "hw.battery.state", "error.type",
                 "exception.type", "exception.message", "exception.stacktrace", "network.connection.subtype", "network.carrier.name"}
SCENARIOS = json.load(open(os.path.join(os.path.dirname(__file__), "..", "scenarios.json")))
SECONDS = {s["id"]: s.get("seconds", 0) for s in (SCENARIOS["scenarios"] if isinstance(SCENARIOS, dict) else SCENARIOS)}
SECONDS.update({s.get("app_scenario", s["id"]): s.get("seconds", 0) for s in (SCENARIOS["scenarios"] if isinstance(SCENARIOS, dict) else SCENARIOS)})
# R1's rate rule (amendment 3): a signal whose manual per-run count has p50 <= 1 passes when the
# arm's presence rate lies inside the Wilson 95 % interval of manual's, widened by this margin.
RATE_MARGIN = 0.10
OVERHEAD = ("cpu_per_s", "main_thread_cpu_s", "footprint_p50_mb", "hangs", "hitches")


def read_csv(path):
    if not os.path.exists(path):
        return []
    with open(path) as f:
        return list(csv.DictReader(f))


def run_dirs(root):
    """The runs the harness didn't void: a run.json with `failed` set never ran its scenario."""
    for name in sorted(os.listdir(root)):
        path = os.path.join(root, name)
        if os.path.isfile(os.path.join(path, "run.json")) and not json.load(open(os.path.join(path, "run.json"))).get("failed"):
            yield path


PRIMED = {s["id"] for s in (SCENARIOS["scenarios"] if isinstance(SCENARIOS, dict) else SCENARIOS)
          if s.get("prepare") == "prime"}


def earlier_processes(scenario, spans, recording_started_ns):
    """In a scenario prepared with a `prime` launch, the processes whose app.start began before
    the recording: the prime, which the scenario doesn't measure and whose last batch may or may
    not arrive before the harness kills it (amendment 1 to theses/agent-launcher.md). Elsewhere
    the launched process itself can start before the host stamps the recording's start."""
    if scenario not in PRIMED or not recording_started_ns:
        return set()
    return {s["resource"].get("process.pid") for s in spans
            if s["name"] == "app.start" and s["start_ns"] < recording_started_ns}


def describe_run(path):
    info = json.load(open(os.path.join(path, "run.json")))
    records = collections.defaultdict(lambda: {"count": 0, "keys": set()})
    resource_keys = set()
    spans = otlp.spans(path)
    earlier = earlier_processes(info.get("scenario"), spans, info.get("record_started_ns"))
    for span in spans:
        if span["resource"].get("process.pid") in earlier:
            continue
        cell = records[("span", span["scope"], span["name"])]
        cell["count"] += 1
        cell["keys"] |= set(span["attributes"]) - VOLATILE_KEYS
        resource_keys |= set(span["resource"])
    for log in otlp.logs(path):
        if log["resource"].get("process.pid") in earlier:
            continue
        cell = records[("log", log["scope"], log["event_name"] or "")]
        cell["count"] += 1
        cell["keys"] |= set(log["attributes"]) - VOLATILE_KEYS
        resource_keys |= set(log["resource"])
    payload = 0
    server_log = os.path.join(path, "server.jsonl")
    if os.path.exists(server_log):
        for line in open(server_log):
            try:
                entry = json.loads(line)
            except ValueError:
                continue
            if earlier and int(entry.get("received_ns") or 0) < info["record_started_ns"]:
                continue
            if entry.get("kind") == "otlp" and str(entry.get("path", "")).startswith("/v1/"):
                payload += int(entry.get("bytes") or 0)
    return {"scenario": info.get("scenario"), "ok": bool(records) or info.get("arm") == "off",
            "records": records, "resource_keys": resource_keys, "payload_bytes": payload,
            "seconds": float(SECONDS.get(info.get("scenario"), 0))}


def core(runs):
    """What every run of an arm has: the (kind, scope, name) set, and for each its attribute keys."""
    if not runs:
        return set(), {}
    names = set.intersection(*(set(r["records"]) for r in runs))
    keys = {n: set.intersection(*(r["records"][n]["keys"] for r in runs)) for n in names}
    return names, keys


def signal_set_rule(base, other, base_name, name, margin=None):
    """R1 (amendment 3). A signal whose manual per-run count has p50 <= 1 passes when the arm's
    presence rate lies inside manual's Wilson 95 % interval, widened by `margin`; every other
    signal must be present in every run of one arm exactly when it is in every run of the other."""
    margin = RATE_MARGIN if margin is None else margin
    passed, notes = True, []
    names = set().union(*(r["records"] for r in base + other))
    sparse = {n for n in names if statistics.median([r["records"][n]["count"] if n in r["records"] else 0
                                                     for r in base]) <= 1}
    for n in sorted(sparse):
        k_base = sum(n in r["records"] for r in base)
        k_other = sum(n in r["records"] for r in other)
        low, high = stats.wilson(k_base, len(base))
        rate = k_other / len(other)
        inside = low - margin - 1e-9 <= rate <= high + margin + 1e-9
        passed &= inside
        if not inside or k_base != len(base) or k_other != len(other):
            notes.append("%s rate %d/%d vs %s %d/%d, interval [%.2f, %.2f]%s" % (
                n, k_other, len(other), base_name, k_base, len(base), low - margin, high + margin,
                "" if inside else " OUTSIDE"))
    base_names, other_names = core(base)[0] - sparse, core(other)[0] - sparse
    missing, extra = base_names - other_names, other_names - base_names
    if missing or extra:
        passed = False
        notes.append("missing %s, extra %s" % (sorted(missing), sorted(extra)))
    return passed, notes


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", required=True)
    parser.add_argument("--arm", action="append", required=True)
    parser.add_argument("--out")
    args = parser.parse_args()

    def parse(spec):
        name, paths = spec.split("=", 1)
        runs, score = paths.split(":", 1)
        return name, runs, score

    base_name, base_runs, base_score = parse(args.base)
    arms = [parse(a) for a in args.arm]
    described = {}
    for name, runs, _ in [(base_name, base_runs, base_score)] + arms:
        by_scenario = collections.defaultdict(list)
        for path in run_dirs(runs):
            run = describe_run(path)
            if run["ok"]:
                by_scenario[run["scenario"]].append(run)
        described[name] = by_scenario

    verdicts = []
    lines = []
    for name, _, score in arms:
        lines.append("## %s vs %s" % (name, base_name))
        r1 = r2 = r3 = True
        for scenario in sorted(described[base_name]):
            base = described[base_name][scenario]
            other = described[name].get(scenario, [])
            if not other:
                lines.append("- %s: no %s runs" % (scenario, name))
                r1 = False
                continue
            base_names, base_keys = core(base)
            other_names, other_keys = core(other)
            passed, notes = signal_set_rule(base, other, base_name, name)
            r1 &= passed
            lines += ["- R1 %s %s" % (scenario, note) for note in notes]
            for n in sorted(base_names & other_names):
                if base_keys[n] != other_keys[n]:
                    r2 = False
                    lines.append("- R2 %s %s: missing keys %s, extra keys %s" % (
                        scenario, n, sorted(base_keys[n] - other_keys[n]), sorted(other_keys[n] - base_keys[n])))
                base_counts = [r["records"][n]["count"] for r in base]
                other_counts = [r["records"][n]["count"] for r in other]
                low, high = min(base_counts) - 1, max(base_counts) + 1
                if not low <= statistics.median(other_counts) <= high:
                    r3 = False
                    lines.append("- R3 %s %s: count p50 %s outside %s's [%d, %d]" % (
                        scenario, n, statistics.median(other_counts), base_name, low, high))
            base_resource = set.intersection(*(r["resource_keys"] for r in base))
            other_resource = set.intersection(*(r["resource_keys"] for r in other))
            if base_resource != other_resource:
                r2 = False
                lines.append("- R2 %s resource: missing %s, extra %s" % (
                    scenario, sorted(base_resource - other_resource), sorted(other_resource - base_resource)))

        # R4: detection against Instruments, from analyze.py's detection.csv.
        r4 = True
        base_detection = {(d["signal"], d["scenario"]): d for d in read_csv(os.path.join(base_score, "detection.csv"))
                          if d.get("tool", "") in ("", "otel")}
        for d in read_csv(os.path.join(score, "detection.csv")):
            if d.get("tool", "") not in ("", "otel"):
                continue
            b = base_detection.get((d["signal"], d["scenario"]))
            if not b or not d.get("recall") or not b.get("recall"):
                continue
            overlap = float(d["recall_high"]) >= float(b["recall_low"]) and float(b["recall_high"]) >= float(d["recall_low"])
            lines.append("- R4 %s/%s recall %s (%s) vs %s (%s)%s" % (
                d["signal"], d["scenario"], d["recall"], d["tp"], b["recall"], b["tp"], "" if overlap else " DISJOINT"))
            r4 &= overlap

        # R5: overhead on the tour, reported here and gated on the device.
        base_metrics = [m for m in read_csv(os.path.join(base_score, "metrics.csv")) if m["signal"] == "overhead" and m["scenario"].startswith("tour")]
        other_metrics = [m for m in read_csv(os.path.join(score, "metrics.csv")) if m["signal"] == "overhead" and m["scenario"].startswith("tour")]
        for metric in OVERHEAD:
            a = [float(m["value"]) for m in base_metrics if m["metric"] == metric and m["value"] not in ("", "None")]
            b = [float(m["value"]) for m in other_metrics if m["metric"] == metric and m["value"] not in ("", "None")]
            if a and b:
                diff = stats.bootstrap_median_difference(b, a)
                lines.append("- R5 %s: %s p50 %.4f, %s p50 %.4f, %s - %s %s" % (
                    metric, base_name, statistics.median(a), name, statistics.median(b), name, base_name,
                    json.dumps(diff, default=str)))
        for label, runs in ((base_name, described[base_name]), (name, described[name])):
            tours = [r for s, rs in runs.items() if s.startswith("tour") for r in rs if r["seconds"]]
            if tours:
                kb_per_min = [r["payload_bytes"] / 1024 / (r["seconds"] / 60) for r in tours]
                lines.append("- R5 payload %s: p50 %.2f KB/min over %d tours" % (label, statistics.median(kb_per_min), len(tours)))
        verdict = {"arm": name, "R1_signal_set": r1, "R2_schema": r2, "R3_counts": r3, "R4_detection": r4}
        verdicts.append(verdict)
        lines.append("verdict: %s" % json.dumps(verdict))

    text = "\n".join(lines)
    print(text)
    if args.out:
        os.makedirs(args.out, exist_ok=True)
        open(os.path.join(args.out, "agent-equivalence.md"), "w").write(text + "\n")
        json.dump(verdicts, open(os.path.join(args.out, "agent-equivalence.json"), "w"), indent=2)


if __name__ == "__main__":
    main()
