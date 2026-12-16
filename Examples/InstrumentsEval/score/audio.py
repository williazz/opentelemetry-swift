#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Scores the `audio` scenario: AudioSessionInstrumentation's `ios.audio.route_change` events against the session
changes the app injected (`truth` signposts with kind=audio), and their `ios.audio.sample_rate` against the sample
rate of the Audio Client instrument's latest HAL I/O thread start.

  score/audio.py <runs dir>... [--out audio.json]

Thesis: audio-thesis.md.
"""

import argparse
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_data  # noqa: E402

SCOPE = "io.opentelemetry.audio-session"
ROUTE = "ios.audio.route_change"
AFTER_S = 1.0
RATE = re.compile(r"I/O Thread Start.*?Sample Rate: ([\d.,]+)\s*(k?Hz)?", re.I)


def io_thread_starts(run):
    """(time_s, sample rate in Hz) of the app's HAL I/O thread starts."""
    out = []
    for schema in ("audio-hal-client-poi", "audio-hal-poi"):
        for r in run.table(schema):
            text = r.text("description") or ""
            m = RATE.search(text)
            if m:
                value = float(m.group(1).replace(",", ""))
                out.append((r.num("timestamp") / 1e9, value * 1000 if (m.group(2) or "").lower() == "khz" else value))
        if out:
            break
    return sorted(set(out))


def score_run(run_dir):
    run = run_data.Run(run_dir)
    out = {"run": run.id, "target": run.info.get("target"), "aligned": run.aligned}
    if not run.aligned:
        return out
    steps = [(start, start + duration, fields) for start, duration, fields in run.truths() if fields.get("kind") == "audio"]
    events = sorted((run.t(l["time_ns"]), l["attributes"]) for l in run.logs
                    if l["scope"] == SCOPE and l["event_name"] == ROUTE)
    starts = io_thread_starts(run)
    used = set()
    step_results = []
    for start, end, fields in steps:
        inside = [k for k, (t, _) in enumerate(events) if start - 0.001 <= t <= end + AFTER_S and k not in used]
        expect = fields.get("expect")
        if expect == "none":
            step_results.append({"step": fields.get("step"), "expect": expect, "events": len(inside)})
            used.update(inside)
            continue
        matching = [k for k in inside if events[k][1].get("ios.audio.route_change.reason") == expect]
        used.update(inside)
        first = events[matching[0]] if matching else None
        step_results.append({"step": fields.get("step"), "expect": expect, "events": len(inside),
                             "matched": bool(matching), "delay_ms": round((first[0] - start) * 1000, 1) if first else None})
    rate_checks = []
    for t, attributes in events:
        before = [rate for at, rate in starts if at <= t + AFTER_S]
        if before and attributes.get("ios.audio.sample_rate") is not None:
            rate_checks.append(abs(float(attributes["ios.audio.sample_rate"]) - before[-1]) < 1)
    out.update({
        "steps": step_results,
        "expected": sum(1 for s in step_results if s["expect"] != "none"),
        "matched": sum(1 for s in step_results if s.get("matched")),
        "unexpected": len(events) - len(used) + sum(s["events"] for s in step_results if s["expect"] == "none"),
        "events": len(events),
        "io_thread_starts": len(starts),
        "rate_checked": len(rate_checks), "rate_match": sum(rate_checks),
        "attributes_complete": sum(1 for _, a in events if all(k in a for k in (
            "ios.audio.route_change.reason", "ios.audio.session.category", "ios.audio.output.port",
            "ios.audio.sample_rate", "ios.audio.io_buffer_duration"))),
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
            if name.endswith("-audio") and os.path.exists(os.path.join(path, "run.json")):
                runs.append(score_run(path))
    scored = [r for r in runs if r.get("aligned")]
    delays = sorted(s["delay_ms"] for r in scored for s in r["steps"] if s.get("delay_ms") is not None)
    summary = {
        "runs": len(runs), "aligned": len(scored),
        "recall": (sum(r["matched"] for r in scored), sum(r["expected"] for r in scored)),
        "unexpected": sum(r["unexpected"] for r in scored),
        "attributes_complete": (sum(r["attributes_complete"] for r in scored), sum(r["events"] for r in scored)),
        "sample_rate": (sum(r["rate_match"] for r in scored), sum(r["rate_checked"] for r in scored)),
        "runs_with_io_thread_starts": sum(1 for r in scored if r["io_thread_starts"]),
        "delay_ms_max": delays[-1] if delays else None,
    }
    if args.out:
        open(args.out, "w").write(json.dumps({"summary": summary, "runs": runs}, indent=1))
    print(json.dumps(summary, indent=1))


if __name__ == "__main__":
    main()
