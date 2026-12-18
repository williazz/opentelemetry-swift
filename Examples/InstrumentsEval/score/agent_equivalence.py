#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Strict offline replay of the historical launcher comparison, not a new device result.

    python3 score/agent_equivalence.py --ledger plan.json --base manual=<runs>:<score> \
        --arm launcher=<runs>:<score> [--arm autostart=<runs>:<score>] [--out <dir>]

Use score.py and analyze.py on each arm. Freeze the ledger before collecting
runs (format: agent_ledger.py and replay_launcher.ledger). Without it, or
with incomplete truth, the verdict is invalid, not a measurement of loss.
R1 uses amendment 3 only for declared sparse events. R2 and R3 require exact
typed variants and counts. R4 additionally requires no recall loss on the
planned denominators. R5 uses the historical independent two-sample bootstrap
and each actual window. Simulator overhead remains report-only.
"""

import argparse
import collections
import csv
import json
import math
import statistics
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

import agent_ledger as ledger
import signals
import stats
from lost_tables import InvalidEvidence, check_truth, require
from run_data import Run

RATE_MARGIN = 0.10
BUDGETS = {"main_thread_pp": 0.2, "cpu_per_s": 0.01, "footprint_p50_mb": 2.0,
           "payload_kb_min": 20.0, "hangs": 0, "hitches": 0}
SCENARIOS = {s["id"]: s for s in json.loads((Path(__file__).parent.parent / "scenarios.json").read_text())["scenarios"]}
PRIMED = {name for name, s in SCENARIOS.items() if s.get("prepare") == "prime"}
INJECTED = {100, 200, 240, 260, 300, 500, 1000, 2000}


def read_csv(directory, filename):
    path = Path(directory) / filename
    require(path.is_file(), f"missing {filename}")
    with path.open() as f:
        return list(csv.DictReader(f))


def earlier_processes(scenario, spans, recording_started_ns):
    """In a scenario prepared with a `prime` launch, the processes whose app.start began before
    the recording: the prime, which the scenario doesn't measure and whose last batch may or may
    not arrive before the harness kills it (amendment 1 to theses/agent-launcher.md). Elsewhere
    the launched process itself can start before the host stamps the recording's start."""
    if scenario not in PRIMED or not recording_started_ns:
        return set()
    return {s["resource"].get("process.pid") for s in spans
            if s["name"] == "app.start" and s["start_ns"] < recording_started_ns}


def signal_set_rule(base, other, base_name, name, *, required=None, sparse=()):
    """Every unlisted signal is deterministic, irrespective of its observed frequency."""
    if not base or len(base) != len(other):
        return False, ["missing or unbalanced runs"]
    if required is None:
        required = set().union(*(r["records"] for r in base + other)) - set(sparse)
    passed, notes = True, []
    for label, runs in ((base_name, base), (name, other)):
        for index, run in enumerate(runs, 1):
            present = set(run["records"])
            missing, extra = required - present, present - required - set(sparse)
            if missing or extra:
                passed = False
                notes.append(f"{label} round {index}: missing {sorted(missing)}, extra series: {len(extra)}")
    return passed, notes


def sparse_rate(base, other, key):
    k = sum(key in r["records"] for r in base)
    m = sum(key in r["records"] for r in other)
    low, high = stats.wilson(k, len(base))
    return {"signal": key, "manual": k, "candidate": m, "n": len(base), "wilson95": [low, high],
            "margin": RATE_MARGIN, "pass": low - RATE_MARGIN <= m / len(other) <= high + RATE_MARGIN}


def detected(run, denominators):
    counts = collections.defaultdict(collections.Counter)
    for scorer in (signals.hangs, signals.network, signals.signposts, signals.launch, signals.crash):
        for pair in scorer(run)[0]:
            signal = pair["signal"]
            if signal == "hang-injected":
                counts[signal, f"{pair['injected_ms']} ms"]["TP" if pair["o_detected"] else "FN"] += 1
            elif signal in {"hang", "http", "signpost", "launch", "resume", "crash"}:
                counts[signal, run.info["scenario"]][pair["outcome"]] += 1
    expected = {(key, run.info["scenario"]): n for key, n in denominators.items()}
    if run.info["scenario"] == "hang":
        expected.update({("hang-injected", f"{ms} ms"): 1 for ms in INJECTED})
    observed = {key: row["TP"] + row["FN"] for key, row in counts.items()}
    require(observed == expected, "R4: incomplete or unexpected per-run truth denominators")
    return counts


def check_detection_csv(score, cells):
    rows = {}
    for row in read_csv(score, "detection.csv"):
        if row.get("tool") not in (None, "", "otel"):
            continue
        key = row["signal"], row["scenario"]
        require(key not in rows, "R4: duplicate detection row")
        if key not in cells and key in (("resume", "all"), ("crash", "all")):
            require(not row["recall"] and not any(int(row[k]) for k in ("tp", "fn", "fp", "runs")),
                    "R4: unexpected detection evidence")
            continue
        rows[key] = row
    require(rows.keys() == cells.keys(), "R4: missing or unexpected detection rows")
    for key, cell in cells.items():
        row = rows[key]
        tp, total = cell["TP"], cell["TP"] + cell["FN"]
        require(int(row["tp"]) == tp and int(row["fn"]) == cell["FN"] and int(row["runs"]) == cell["runs"]
                and int(row.get("fp") or 0) == cell["FP"], "R4: stale detection counts")
        for field, expected in zip(("recall", "recall_low", "recall_high"), (tp / total, *stats.wilson(tp, total))):
            require(float(row[field]) == round(expected, 4), f"R4: stale {field}")


def tour(run, payload, rows):
    raw = {m["metric"]: m for m in signals.overhead(run)[1]}
    metrics = {}
    for row in rows:
        require(row["metric"] not in metrics and row["scenario"] == "tour-on", "R5: duplicate or wrong tour row")
        metrics[row["metric"]] = row
    for metric in ("main_thread_cpu_s", "cpu_s", "cpu_per_s", "footprint_p50_mb", "hangs", "hitches", "otlp_bytes"):
        value = raw[metric]["value"]
        require(value is not None and math.isfinite(value) and value >= 0 and metric in metrics
                and float(metrics[metric]["value"]) == value, f"R5: missing or stale {metric}")
    start, end = run.window()
    seconds = end - start
    require(float(metrics["cpu_s"]["window_s"]) == round(seconds, 3), "R5: stale CPU window")
    recording = (run.info["record_ended_ns"] - run.info["record_started_ns"]) / 1e9
    require(payload > 0 and 0 < seconds <= recording, "R5: missing in-recording payload or invalid window")
    return {"main_thread_pp": signals.main_thread_busy(run, start, end) * 100 / seconds,
            "payload_kb_min": payload * 60 / 1024 / recording,
            **{k: raw[k]["value"] for k in ("cpu_per_s", "footprint_p50_mb", "hangs", "hitches")}}


def read_arm(plan, label, root, score):
    rounds = range(1, ledger.ROUNDS[plan["target"]] + 1)
    expected = {(s, i) for s in plan["scenarios"] for i in rounds}
    manifest = {}
    for row in read_csv(score, "runs.csv"):
        require(row["run_id"] not in manifest and row["ok"] == row["measured"] == "1", "invalid runs.csv")
        manifest[row["run_id"]] = row
    metrics = collections.defaultdict(list)
    for row in read_csv(score, "metrics.csv"):
        require(row["metric"] != "scorer_error", "scorer error in metrics.csv")
        if row["signal"] == "overhead":
            metrics[row["run_id"]].append(row)
    runs, tours, hashes = {}, {}, set()
    cells = collections.defaultdict(collections.Counter)
    for path in sorted(Path(root).glob("*/run.json")):
        run = Run(str(path.parent))
        info = run.info
        scenario, number = key = (info["scenario"], info["round"])
        require(type(number) is int and key in expected and key not in runs, f"{label}: duplicate or unexpected run")
        require(not info.get("failed") and info["measured"] == 1 and info["target"] == plan["target"]
                and info["agent_arm"] == label and info["arm"] == "on" and info["app_sha256"]
                and info["app_scenario"] == SCENARIOS[scenario]["app_scenario"], f"{label}: invalid run metadata")
        row = manifest.pop(run.id, None)
        require(row and row["scenario"] == scenario and int(row["round"]) == number
                and row["app_sha256"] == info["app_sha256"] and int(row["started_ns"]) == info["record_started_ns"],
                f"{label}: missing or stale runs.csv entry")
        hashes.add(info["app_sha256"])
        try:
            check_truth(run)
            earlier = earlier_processes(scenario, run.spans, info["record_started_ns"])
            runs[key] = ledger.describe(run, plan, earlier)
            for (signal, group), counts in detected(run, plan["scenarios"][scenario]["detection"]).items():
                for cell in ([group] if signal == "hang-injected" else [group, "all"]):
                    cells[signal, cell].update(counts)
                    cells[signal, cell]["runs"] += 1
            if scenario == "tour-on":
                tours[number] = tour(run, runs[key]["payload_bytes"], metrics.pop(run.id, []))
        except InvalidEvidence as error:
            raise InvalidEvidence(f"{label} {scenario} round {number}: {error}") from error
    require(runs.keys() == expected, f"{label}: missing scenario/round pairs: {sorted(expected - runs.keys())}")
    require(not manifest and not metrics, f"{label}: unmatched CSV rows")
    require(len(hashes) == 1, f"{label}: mixed binaries")
    check_detection_csv(score, cells)
    return {"hash": hashes.pop(), "runs": runs, "cells": cells, "tours": [tours[i] for i in rounds]}


def compare(plan, base, other, name):
    if name == "launcher":
        require(base["hash"] == other["hash"], "launcher must use the manual binary")
    flags = {"R1_signal_set": True, "R2_schema": True, "R3_counts": True, "R4_detection": True}
    notes, rates = [], []
    for scenario, spec in plan["scenarios"].items():
        runs = [[arm["runs"][scenario, i] for i in range(1, len(arm["tours"]) + 1)] for arm in (base, other)]
        required = {ledger.identity(r) for r in spec["signals"] if not r.get("sparse")}
        sparse = {ledger.identity(r) for r in spec["signals"] if r.get("sparse")}
        ok, messages = signal_set_rule(*runs, "manual", name, required=required, sparse=sparse)
        flags["R1_signal_set"] &= ok
        notes.extend(f"R1 {scenario}: {msg}" for msg in messages)
        for key in sorted(sparse):
            rate = sparse_rate(*runs, key)
            rates.append({"scenario": scenario, **rate})
            flags["R1_signal_set"] &= rate["pass"]
            notes.append(f"R1 sparse {scenario} {key}: {rate['manual']}/{rate['n']} vs "
                         f"{rate['candidate']}/{rate['n']} {'pass' if rate['pass'] else 'FAIL'}")
        for label, group in zip(("manual", name), runs):
            for index, run in enumerate(group, 1):
                for flag, field in (("R2_schema", "schema_errors"), ("R3_counts", "count_errors")):
                    for message in sorted(run[field]):
                        flags[flag] = False
                        notes.append(f"{flag} {label} {scenario} round {index}: {message}")
    for key, a in sorted(base["cells"].items()):
        b = other["cells"][key]
        total = a["TP"] + a["FN"]
        al, ah = stats.wilson(a["TP"], total)
        bl, bh = stats.wilson(b["TP"], total)
        ok = b["TP"] >= a["TP"] and bl <= ah and al <= bh and b["FP"] <= a["FP"]
        flags["R4_detection"] &= ok
        notes.append(f"R4 {key}: manual {a['TP']}/{total}, {name} {b['TP']}/{total}, "
                     f"FP {a['FP']} vs {b['FP']} {'pass' if ok else 'FAIL'}")
    overhead = {}
    for metric, limit in BUDGETS.items():
        a, b = ([tour[metric] for tour in arm["tours"]] for arm in (base, other))
        low, high = stats.bootstrap_median_difference(b, a)
        before, after = statistics.median(a), statistics.median(b)
        overhead[metric] = {"manual": before, "candidate": after, "delta": after - before, "ci95": [low, high],
                            "limit": limit, "pass": high <= limit or math.isclose(high, limit, rel_tol=0, abs_tol=1e-12),
                            "n": len(a)}
    device = plan["target"] == "device"
    r5 = all(m["pass"] for m in overhead.values())
    return {"arm": name, "target": plan["target"], "runs_per_arm": len(base["runs"]), "valid": True,
            **flags, "R5_overhead": r5, "R5_gated": device, "overhead": overhead, "sparse": rates,
            "metric_scenarios": sorted(s for s, spec in plan["scenarios"].items() if spec["batches"]["metrics"]),
            "notes": notes, "pass": all(flags.values()) and (r5 or not device)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", required=True)
    parser.add_argument("--arm", action="append", required=True)
    parser.add_argument("--ledger")
    parser.add_argument("--out")
    args = parser.parse_args()
    specs = {}
    for arg in [args.base, *args.arm]:
        name, paths = arg.split("=", 1)
        if name in specs or (not specs and name != "manual") or name not in {"manual", "launcher", "autostart"}:
            parser.error("use manual as base and distinct launcher/autostart arms")
        specs[name] = paths.split(":", 1)
    verdicts = []
    for name in list(specs)[1:]:
        try:
            plan = ledger.load(args.ledger)
            require(name == "launcher" or plan["target"] == "simulator", "unexpected device arm")
            base = read_arm(plan, "manual", *specs["manual"])
            other = read_arm(plan, name, *specs[name])
            verdicts.append(compare(plan, base, other, name))
        except (OSError, EOFError, ValueError, KeyError, TypeError, AttributeError, IndexError, ArithmeticError,
                csv.Error, ET.ParseError) as error:
            reason = str(error) if isinstance(error, InvalidEvidence) else f"malformed or missing evidence ({type(error).__name__})"
            verdicts.append({"arm": name, "valid": False, "pass": False, "reason": reason})
    lines = []
    for verdict in verdicts:
        lines.append(f"## {verdict['arm']} vs manual")
        lines.extend("- " + note for note in verdict.get("notes", []))
        lines.extend(f"- R5 {metric}: {json.dumps(result)}" for metric, result in verdict.get("overhead", {}).items())
        lines.append("verdict: " + json.dumps({k: v for k, v in verdict.items() if k not in ("notes", "overhead", "sparse")}))
    text = "\n".join(lines)
    print(text)
    if args.out:
        out = Path(args.out)
        out.mkdir(exist_ok=True, parents=True)
        (out / "agent-equivalence.md").write_text(text + "\n")
        (out / "agent-equivalence.json").write_text(json.dumps(verdicts, indent=2, allow_nan=False) + "\n")
    return 0 if all(v["pass"] for v in verdicts) else 1


if __name__ == "__main__":
    sys.exit(main())
