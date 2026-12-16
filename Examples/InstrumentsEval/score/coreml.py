#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Scores the `coreml` scenario: CoreMLInstrumentation's `ios.coreml.load` and `ios.coreml.compile` spans against
the compilations and loads the app made (`truth` signposts with kind=coreml) and, where the Core ML instrument
recorded them, against its `coreml-os-signpost` intervals.

  score/coreml.py <runs dir>... [--out coreml.json]

Thesis: coreml-thesis.md.
"""

import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_data  # noqa: E402
import stats  # noqa: E402

SCOPE = "io.opentelemetry.coreml"
MATCH_S = 0.005


def score_run(run_dir):
    run = run_data.Run(run_dir)
    out = {"run": run.id, "target": run.info.get("target"), "aligned": run.aligned}
    if not run.aligned:
        return out
    steps = [(start, duration, fields) for start, duration, fields in run.truths() if fields.get("kind") == "coreml"]
    spans = [s for s in run.spans if s["scope"] == SCOPE]
    used = set()
    pairs = []
    for start, duration, fields in steps:
        name = "ios.coreml.compile" if fields["step"] == "compile" else "ios.coreml.load"
        candidates = [(abs(run.t(s["start_ns"]) - start), k) for k, s in enumerate(spans)
                      if k not in used and s["name"] == name and abs(run.t(s["start_ns"]) - start) <= MATCH_S]
        if not candidates:
            pairs.append({"step": fields["step"], "matched": False})
            continue
        _, k = min(candidates)
        used.add(k)
        s = spans[k]
        a = s["attributes"]
        end = run.t(s["end_ns"])
        units_ok = fields.get("units") is None or a.get("ios.coreml.compute_units") == fields["units"]
        async_ok = a.get("ios.coreml.async") == (fields["step"] == "load-async")
        error_ok = (a.get("error.type") is not None) == (fields.get("expect") == "error")
        pairs.append({"step": fields["step"], "matched": True,
                      "start_err_ms": (run.t(s["start_ns"]) - start) * 1000,
                      "end_err_ms": (end - (start + duration)) * 1000,
                      "attributes_ok": units_ok and async_ok and error_ok and a.get("ios.coreml.model.name") in ("EvalNN", "Missing")})
    instrument = []
    for r in run.table("coreml-os-signpost"):
        label = (r.text("event-label") or r.text("event-type") or "").lower()
        if "load" in label or "compil" in label:
            instrument.append((r.num("start") / 1e9, r.num("duration") / 1e9, label))
    instrument_pairs = []
    for start, duration, label in instrument:
        name = "ios.coreml.compile" if "compil" in label else "ios.coreml.load"
        near = [s for s in spans if s["name"] == name and abs(run.t(s["start_ns"]) - start) <= 0.05]
        if near:
            s = min(near, key=lambda s: abs(run.t(s["start_ns"]) - start))
            instrument_pairs.append({"label": label, "start_err_ms": (run.t(s["start_ns"]) - start) * 1000,
                                     "dur_err_ms": ((s["end_ns"] - s["start_ns"]) / 1e9 - duration) * 1000})
        else:
            instrument_pairs.append({"label": label, "start_err_ms": None})
    out.update({
        "steps": len(steps), "matched": sum(p["matched"] for p in pairs),
        "attributes_ok": sum(1 for p in pairs if p.get("attributes_ok")),
        "extra_spans": len(spans) - len(used),
        "start_err_ms": [round(p["start_err_ms"], 3) for p in pairs if p["matched"]],
        "end_err_ms": [round(p["end_err_ms"], 3) for p in pairs if p["matched"]],
        "instrument_intervals": len(instrument),
        "instrument_matched": sum(1 for p in instrument_pairs if p["start_err_ms"] is not None),
        "instrument_start_err_ms": [round(p["start_err_ms"], 3) for p in instrument_pairs if p["start_err_ms"] is not None],
        "instrument_dur_err_ms": [round(p["dur_err_ms"], 3) for p in instrument_pairs if p["start_err_ms"] is not None],
    })
    return out


def abs_p95(values):
    return stats.percentile(sorted(abs(v) for v in values), 0.95) if values else None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("runs", nargs="+")
    parser.add_argument("--out")
    args = parser.parse_args()
    runs = []
    for root in args.runs:
        for name in sorted(os.listdir(root)):
            path = os.path.join(root, name)
            if name.endswith("-coreml") and os.path.exists(os.path.join(path, "run.json")):
                runs.append(score_run(path))
    scored = [r for r in runs if r.get("aligned")]
    summary = {
        "runs": len(runs), "aligned": len(scored),
        "recall": (sum(r["matched"] for r in scored), sum(r["steps"] for r in scored)),
        "attributes_ok": sum(r["attributes_ok"] for r in scored),
        "extra_spans": sum(r["extra_spans"] for r in scored),
        "start_abs_p95_ms": abs_p95([v for r in scored for v in r["start_err_ms"]]),
        "end_abs_p95_ms": abs_p95([v for r in scored for v in r["end_err_ms"]]),
        "instrument": (sum(r["instrument_matched"] for r in scored), sum(r["instrument_intervals"] for r in scored)),
        "instrument_start_abs_p95_ms": abs_p95([v for r in scored for v in r["instrument_start_err_ms"]]),
        "instrument_dur_abs_p95_ms": abs_p95([v for r in scored for v in r["instrument_dur_err_ms"]]),
    }
    if args.out:
        open(args.out, "w").write(json.dumps({"summary": summary, "runs": runs}, indent=1))
    print(json.dumps(summary, indent=1))


if __name__ == "__main__":
    main()
