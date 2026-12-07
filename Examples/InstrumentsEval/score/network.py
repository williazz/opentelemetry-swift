#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Scores the `netflap` and `netcost` scenarios: connectivity on every signal against the host's
own NWPathMonitor (path.jsonl), `network.change` recall, precision and rate under flapping, and the
CPU each connectivity processor adds per signal.

  score/network.py before=<runs dir> after=<runs dir> [--out network.json]

A runs dir holds one folder per run, as mac/run.py writes them.
"""

import argparse
import json
import os
import statistics
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import otlp  # noqa: E402
import stats  # noqa: E402

SCOPE = "HackerNewsDemo.InstrumentsEval"
TYPE = "network.connection.type"
# A signal this close to a path change may carry either side of it; it is scored apart.
AMBIGUOUS_NS = 300_000_000
# An event is the report of a path change when its timestamp is this close and its type matches.
MATCH_NS = 250_000_000


def path_type(line):
    if line["status"] != "satisfied":
        return "unavailable" if line["status"] == "unsatisfied" else "unknown"
    uses = line.get("uses", [])
    for interface, value in (("wifi", "wifi"), ("cellular", "cell"), ("wired", "wired")):
        if interface in uses:
            return value
    return "unknown"


def truth_timeline(run_dir):
    timeline = []
    with open(os.path.join(run_dir, "path.jsonl")) as f:
        for line in f:
            if line.strip():
                entry = json.loads(line)
                state = path_type(entry)
                if not timeline or timeline[-1][1] != state:
                    timeline.append((entry["t_ns"], state))
    return timeline


def state_at(timeline, t_ns):
    state = None
    for at, value in timeline:
        if at > t_ns:
            break
        state = value
    return state


def near_change(timeline, t_ns, window):
    return any(abs(at - t_ns) <= window for at, _ in timeline[1:])


def flap_window(info):
    flaps = [a["requested_ns"] for a in info.get("actions", []) if a.get("flap")]
    return (min(flaps), max(flaps) + 1_000_000_000) if flaps else None


def score_flap(run_dir):
    info = json.load(open(os.path.join(run_dir, "run.json")))
    timeline = truth_timeline(run_dir)
    spans = otlp.spans(run_dir)
    logs = otlp.logs(run_dir)
    signals = {
        "span": [(s["start_ns"], s["attributes"]) for s in spans if s["scope"] == SCOPE and s["name"] == "eval.tick"],
        "log": [(r["time_ns"], r["attributes"]) for r in logs if r["scope"] == SCOPE and r["body"] == "eval.net"],
        "http": [(s["start_ns"], s["attributes"]) for s in spans
                 if "/eval/bytes" in str(s["attributes"].get("url.full") or s["attributes"].get("http.url") or "")],
    }
    result = {"run": os.path.basename(run_dir), "changes": len(timeline) - 1, "signals": {}}
    for kind, items in signals.items():
        clear = [(t, a) for t, a in items if not near_change(timeline, t, AMBIGUOUS_NS)]
        result["signals"][kind] = {
            "n": len(items),
            "carrying": sum(1 for _, a in items if TYPE in a),
            "clear": len(clear),
            "clear_correct": sum(1 for t, a in clear if a.get(TYPE) == state_at(timeline, t)),
            "values": sorted({str(a.get(TYPE)) for _, a in items}),
        }

    window = flap_window(info)
    events = sorted((r for r in logs if r["event_name"] == "network.change"), key=lambda r: r["time_ns"])
    changes = timeline[1:]
    isolated = [c for c in changes if not (window and window[0] <= c[0] <= window[1])]
    commands = [a for a in info.get("actions", []) if a["action"] in ("net-down", "net-up") and not a.get("flap")]
    matched, errors, command_lags, delays = 0, [], [], []
    for at, state in isolated:
        candidates = [e for e in events if e["attributes"].get(TYPE) == state and abs(e["time_ns"] - at) <= MATCH_NS]
        if candidates:
            event = min(candidates, key=lambda e: abs(e["time_ns"] - at))
            matched += 1
            errors.append((event["time_ns"] - at) / 1e6)
            before = [a for a in commands if a["requested_ns"] <= event["time_ns"]]
            if before:
                command_lags.append((event["time_ns"] - before[-1]["returned_ns"]) / 1e6)
    true_events, chained = 0, 0
    previous = state_at(timeline, events[0]["time_ns"] - MATCH_NS) if events else None
    for event in events:
        state = event["attributes"].get(TYPE)
        if any(s == state and abs(at - event["time_ns"]) <= MATCH_NS for at, s in changes):
            true_events += 1
        if event["attributes"].get("network.connection.previous.type") == previous:
            chained += 1
        previous = state
        delays.append((event["observed_ns"] - event["time_ns"]) / 1e6)
    in_flap = [e for e in events if window and window[0] <= e["time_ns"] <= window[1]]
    result["events"] = {
        "n": len(events), "in_flap": len(in_flap), "flap_changes": len(changes) - len(isolated),
        "isolated_changes": len(isolated), "isolated_reported": matched, "true": true_events, "chained": chained,
        "last_matches_final": bool(events) and events[-1]["attributes"].get(TYPE) == timeline[-1][1],
        "start_errors_ms": errors, "command_lags_ms": command_lags, "emission_delays_ms": delays,
        "duration_s": (info["record_ended_ns"] - info["record_started_ns"]) / 1e9,
    }
    return result


def score_cost(run_dir):
    for record in otlp.logs(run_dir):
        if record["event_name"] == "eval.cost":
            a = record["attributes"]
            parse = lambda key: [float(x) for x in a[key].split(",")]  # noqa: E731
            spans = [c - p for c, p in zip(parse("eval.cost.span_connected_ns"), parse("eval.cost.span_plain_ns"))]
            logs = [c - p for c, p in zip(parse("eval.cost.log_connected_ns"), parse("eval.cost.log_plain_ns"))]
            return {"run": os.path.basename(run_dir), "attributes": a["eval.cost.attribute_count"],
                    "span_added_ns": statistics.median(spans), "log_added_ns": statistics.median(logs),
                    "span_plain_ns": statistics.median(parse("eval.cost.span_plain_ns")),
                    "log_plain_ns": statistics.median(parse("eval.cost.log_plain_ns"))}
    return None


def summarize(flaps, costs):
    out = {"runs": len(flaps)}
    for kind in ("span", "log", "http"):
        rows = [f["signals"][kind] for f in flaps]
        n, carrying = sum(r["n"] for r in rows), sum(r["carrying"] for r in rows)
        clear, correct = sum(r["clear"] for r in rows), sum(r["clear_correct"] for r in rows)
        out[kind] = {"n": n, "carrying": carrying, "carrying_ci": stats.wilson(carrying, n),
                     "clear": clear, "correct": correct, "correct_ci": stats.wilson(correct, clear),
                     "min_run_carrying": min((r["carrying"] / r["n"]) if r["n"] else 0 for r in rows) if rows else None,
                     "values": sorted({v for r in rows for v in r["values"]})}
    events = [f["events"] for f in flaps]
    isolated = sum(e["isolated_changes"] for e in events)
    reported = sum(e["isolated_reported"] for e in events)
    total = sum(e["n"] for e in events)
    out["events"] = {
        "isolated": isolated, "reported": reported, "recall_ci": stats.wilson(reported, isolated),
        "n": total, "true": sum(e["true"] for e in events), "precision_ci": stats.wilson(sum(e["true"] for e in events), total),
        "chained": sum(e["chained"] for e in events),
        "per_run": stats.summary([e["n"] for e in events]),
        "max_per_run": max((e["n"] for e in events), default=0),
        "in_flap_per_run": stats.summary([e["in_flap"] for e in events]),
        "flap_changes_per_run": stats.summary([e["flap_changes"] for e in events]),
        "last_matches_final": sum(1 for e in events if e["last_matches_final"]),
        "start_error_ms": stats.summary(sorted(x for e in events for x in e["start_errors_ms"])),
        "command_lag_ms": stats.summary(sorted(x for e in events for x in e["command_lags_ms"])),
        "emission_delay_ms": stats.summary(sorted(x for e in events for x in e["emission_delays_ms"])),
    }
    if costs:
        out["cost"] = {
            "attributes": sorted({c["attributes"] for c in costs}),
            "span_added_ns": stats.summary(sorted(c["span_added_ns"] for c in costs)),
            "log_added_ns": stats.summary(sorted(c["log_added_ns"] for c in costs)),
            "span_plain_ns": stats.summary(sorted(c["span_plain_ns"] for c in costs)),
            "log_plain_ns": stats.summary(sorted(c["log_plain_ns"] for c in costs)),
        }
    return out


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("arms", nargs="+", help="label=<runs dir>")
    parser.add_argument("--out")
    parser.add_argument("--measured", type=int, default=1)
    args = parser.parse_args()
    report = {}
    for arm in args.arms:
        label, root = arm.split("=", 1)
        flaps, costs, runs = [], [], []
        for name in sorted(os.listdir(root)):
            run_dir = os.path.join(root, name)
            info_path = os.path.join(run_dir, "run.json")
            if not os.path.exists(info_path):
                continue
            info = json.load(open(info_path))
            if info.get("measured", 1) != args.measured:
                continue
            if info["app_scenario"] == "netflap":
                flaps.append(score_flap(run_dir))
            elif info["app_scenario"] == "netcost":
                cost = score_cost(run_dir)
                if cost:
                    costs.append(cost)
        report[label] = {"summary": summarize(flaps, costs), "flap_runs": flaps, "cost_runs": costs}
    text = json.dumps(report, indent=1, default=str)
    if args.out:
        open(args.out, "w").write(text)
    for label, arm in report.items():
        print(label, json.dumps(arm["summary"], default=str))


if __name__ == "__main__":
    main()
