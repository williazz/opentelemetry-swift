#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Run timeline: every measured run on each Mac, coloured by scenario group. timeline.py <out.svg> <runs dir>..."""
import glob
import json
import os
import sys

GROUPS = [("launch", ("launch-cold", "launch-warm", "bgfg"), "#0072B2"),
          ("main thread", ("hang", "anr", "jitter"), "#E69F00"),
          ("network", ("network", "retry"), "#56B4E9"),
          ("vitals", ("cpu", "memory"), "#D55E00"),
          ("spans, screens, crash", ("signpost", "nav", "crash"), "#009E73"),
          ("overhead tour", ("tour-on", "tour-noreplay", "tour-off"), "#CC79A7")]
COLOR = {s: c for _, ss, c in GROUPS for s in ss}
rows = [dict(json.load(open(p)), run_id=os.path.basename(os.path.dirname(p))) for root in sys.argv[2:] for p in glob.glob(os.path.join(root, "*", "run.json"))]
rows = [r for r in rows if r.get("measured") == 1]
macs = sorted({r["computer"] for r in rows})
t0 = min(int(r["record_started_ns"]) for r in rows)
t1 = max(int(r["record_ended_ns"]) for r in rows)
minutes = (t1 - t0) / 60e9
W, L, R, T, RH = 860, 90, 20, 40, 34
X = lambda ns: L + (W - L - R) * (ns - t0) / (t1 - t0)
H = T + RH * len(macs) + 70
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" role="img" aria-labelledby="tt td" font-family="Inter,system-ui,sans-serif" font-size="12">',
       '<title id="tt">Measured run timeline</title>',
       f'<desc id="td">{len(rows)} measured runs over {minutes:.0f} minutes on {len(macs)} Revyl Macs, odd rounds on Mac 1 and even rounds on Mac 2, each round in a seeded random order. Each block is one xctrace recording, coloured by scenario group.</desc>',
       '<rect width="100%" height="100%" fill="#fff"/>',
       f'<text x="0" y="16" font-weight="600" fill="#1e1e20">{len(rows)} measured runs, {minutes:.0f} min, two Macs in parallel</text>']
for m in range(0, int(minutes) + 1, 10):
    x = L + (W - L - R) * m / minutes
    out.append(f'<line x1="{x:.1f}" x2="{x:.1f}" y1="{T - 6}" y2="{T + RH * len(macs)}" stroke="rgba(0,0,0,.11)"/><text x="{x:.1f}" y="{T + RH * len(macs) + 14}" text-anchor="middle" fill="#6a6a6f">{m} min</text>')
for i, mac in enumerate(macs):
    y = T + RH * i
    out.append(f'<text x="{L - 8}" y="{y + 20}" text-anchor="end" fill="#1e1e20">Mac {i + 1}</text>')
    for r in rows:
        if r["computer"] != mac:
            continue
        a, b = int(r["record_started_ns"]), int(r["record_ended_ns"])
        out.append(f'<rect x="{X(a):.1f}" y="{y + 6}" width="{max(X(b) - X(a), 1):.1f}" height="22" fill="{COLOR[r["scenario"]]}"><title>{r["run_id"]}</title></rect>')
lx = L
for name, _, color in GROUPS:
    out.append(f'<rect x="{lx}" y="{H - 30}" width="12" height="12" fill="{color}"/><text x="{lx + 16}" y="{H - 20}" fill="#1e1e20">{name}</text>')
    lx += 16 + 7.2 * len(name) + 18
out.append("</svg>")
open(sys.argv[1], "w").write("\n".join(out))
