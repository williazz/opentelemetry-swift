#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Points of Interest breakdown per arm: SignPostIntegration's intervals by span kind (sequential, concurrent,
explicit start), the three overlapping spans by name, spans that began before the recording, and whether each
interval's signpost ID is its span's ID. From REVL-48947. Thesis: poi-thesis.md.

  score/poi.py <score root> <runs root> > poi.json

<score root>/<arm>/ is score.py's output for the runs in <runs root>/<arm>/.
"""
import csv, json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_data  # noqa: E402
import stats  # noqa: E402

score_root, runs_root = sys.argv[1], sys.argv[2]


def kind(p):
    if p.get("retimed") == "True":
        return "explicit start and end time"
    if p.get("backdated") == "True":
        return "explicit start time"
    if p.get("concurrent") == "True":
        return "concurrent"
    return "sequential"


def summary(values):
    values = [float(v) for v in values if v not in ("", None)]
    if not values:
        return None
    a = sorted(abs(v) for v in values)
    return {"n": len(values), "p50": round(stats.percentile(values, 0.5), 3),
            "abs_p95": round(stats.percentile(a, 0.95), 3), "abs_max": round(a[-1], 3)}


out = {}
for arm in sorted(os.listdir(score_root)):
    runs = {r["run_id"]: r for r in csv.DictReader(open(os.path.join(score_root, arm, "runs.csv")))}
    ok = {k for k, r in runs.items() if r["ok"] == "1" and r["measured"] == "1"}
    pairs = [p for p in csv.DictReader(open(os.path.join(score_root, arm, "pairs.csv")))
             if p["signal"] == "signpost" and p["run_id"] in ok]
    early, ids = set(), {"intervals": 0, "id_is_span_id": 0, "name_matches": 0}
    for run_id in ok:
        r = run_data.Run(os.path.join(runs_root, arm, run_id))
        by_id = {int(s["span_id"], 16): s for s in r.spans}
        for s in r.spans:
            if r.t(s["start_ns"]) < 0 < r.t(s["end_ns"]):
                early.add((run_id, s["name"]))
        for x in r.intervals():
            if x.text("subsystem") != "OpenTelemetry" or x.text("name") != "Span":
                continue
            ids["intervals"] += 1
            identifier = x.text("identifier") or ""
            span = by_id.get(int(identifier, 16)) if identifier.startswith("0x") else None
            if span:
                ids["id_is_span_id"] += 1
                ids["name_matches"] += span["name"] == x.text("start-message")
    arm_out = {"runs": len(ok), "runs_failed": len(runs) - len(ok), "signpost_ids": ids,
               "outcomes": {o: sum(p["outcome"] == o for p in pairs) for o in ("TP", "FN", "FP")}, "kinds": {}}
    groups = {}
    for p in pairs:
        if p["outcome"] != "TP":
            continue
        k = kind(p)
        groups.setdefault(k, []).append(p)
        if k.startswith("explicit"):
            groups.setdefault("explicit, began in recording" if (p["run_id"], p["name"]) not in early
                              else "explicit, began before recording", []).append(p)
        if p["name"].startswith("eval.span.concurrent."):
            groups.setdefault(p["name"], []).append(p)
        if k.startswith("explicit"):
            groups.setdefault("explicit: " + p["name"].split(".")[0] + "." + p["name"].split(".")[1]
                              if p["name"].count(".") else p["name"], []).append(p)
    for k, ps in sorted(groups.items()):
        arm_out["kinds"][k] = {m: summary(p[m] for p in ps) for m in ("start_err_ms", "end_err_ms", "dur_err_ms")}
    out[arm] = arm_out
json.dump(out, sys.stdout, indent=1)
