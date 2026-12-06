#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""MDN-palette diagrams of the harness. report/diagrams.py <out dir>"""
import os
import sys
OUT = sys.argv[1] if len(sys.argv) > 1 else "."
Y, B, P, BR = "#fff2cc", "#cfe2f3", "#f4cccc", "#b45f06"
FONT = 'font-family="Inter,system-ui,sans-serif" font-size="12"'


def box(x, y, w, h, fill, lines, dashed=False, actor=None):
    s = [f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{fill}" stroke="#000"{" stroke-dasharray=\"5 3\"" if dashed else ""}/>']
    for i, line in enumerate(lines):
        s.append(f'<text x="{x + w / 2}" y="{y + h / 2 - (len(lines) - 1) * 7 + i * 14 + 4}" text-anchor="middle" fill="#000">{line}</text>')
    if actor:
        s.append(f'<text x="{x + w / 2}" y="{y + h + 14}" text-anchor="middle" fill="#555" font-size="10.5">{actor}</text>')
    return "".join(s)


def arrow(x1, y1, x2, y2, label=None, dashed=False):
    s = f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="#000" marker-end="url(#a)"{" stroke-dasharray=\"5 3\"" if dashed else ""}/>'
    if label:
        s += f'<text x="{(x1 + x2) / 2}" y="{min(y1, y2) - 5}" text-anchor="middle" fill="{BR}" font-size="10.5">{label}</text>'
    return s


def svg(name, w, h, title, desc, body):
    head = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}" role="img" aria-labelledby="t d" {FONT}>'
            f'<title id="t">{title}</title><desc id="d">{desc}</desc><rect width="100%" height="100%" fill="#fff"/>'
            '<defs><marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0 0L10 5L0 10z" fill="#000"/></marker></defs>')
    open(os.path.join(OUT, name), "w").write(head + body + "</svg>")


def bracket(x1, x2, y, label, sub=None):
    s = f'<path d="M{x1} {y + 8}V{y}H{x2}V{y + 8}" fill="none" stroke="{BR}"/><text x="{(x1 + x2) / 2}" y="{y - 6}" text-anchor="middle" fill="{BR}" font-weight="600">{label}</text>'
    if sub:
        s += f'<text x="{(x1 + x2) / 2}" y="{y - 20}" text-anchor="middle" fill="{BR}" font-size="10.5">{sub}</text>'
    return s


# Today: how the fork checks its instrumentations.
body = bracket(20, 470, 40, "What CI checks today", "presence: did the event arrive?")
body += box(20, 60, 130, 50, Y, ["HackerNewsDemo", "IntegrationTest"], actor="simulator")
body += arrow(150, 85, 180, 85, "OTLP")
body += box(180, 60, 120, 50, B, ["otelcol", "file exporter"], actor="collector")
body += arrow(300, 85, 330, 85)
body += box(330, 60, 140, 50, Y, ["assert names", "and attributes"], actor="Swift test")
body += bracket(510, 780, 40, "Not checked", "accuracy: was it right?")
body += box(510, 60, 270, 50, P, ["no ground truth for timing, values,", "missed or false events"], dashed=True, actor="gap")
body += f'<text x="20" y="150" fill="{BR}" font-size="10.5">1. Scripts/compare-app-launch-accuracy.py compares app.start only, and its xctrace path assumes Hangs cannot record on the simulator.</text>'
svg("today.svg", 800, 160, "How the fork checks its instrumentations today",
    "The demo app sends OTLP to a collector and a Swift test asserts event names and attributes. Nothing compares the events with an independent truth, so timing errors, wrong values, missed and false events go unseen.", body)

# Proposed: the eval harness.
body = bracket(20, 300, 40, "Run", "one scenario, ~40 s")
body += box(20, 60, 120, 54, Y, ["round.py", "seeded order"], actor="Mac script")
body += arrow(140, 87, 170, 87)
body += box(170, 60, 130, 54, Y, ["run.py", "xctrace record"])
body += bracket(330, 560, 40, "Two records of one run", "same clock via sync signposts")
body += box(330, 60, 230, 24, B, ["xctrace: hangs, signposts, CPU, frames"])
body += box(330, 90, 230, 24, B, ["OTLP via fault server: spans, logs"])
body += arrow(300, 72, 330, 72)
body += arrow(300, 102, 330, 102)
body += bracket(590, 780, 40, "Score", "OTel minus truth")
body += box(590, 60, 190, 54, Y, ["score.py, analyze.py", "pairs, errors, recall"], actor="Python, any host")
body += arrow(560, 87, 590, 87)
body += box(330, 130, 230, 24, B, ["footprint 0.25 s, .ips crash report"])
body += '<path d="M235 114V142H326" fill="none" stroke="#000" marker-end="url(#a)"/>'
body += '<path d="M560 142H575V100H586" fill="none" stroke="#000" marker-end="url(#a)"/>'
body += f'<text x="20" y="182" fill="{BR}" font-size="10.5">1. HTTP truth is the fault server log, because HTTP Traffic records nothing on the simulator.</text>'
body += f'<text x="20" y="197" fill="{BR}" font-size="10.5">2. Memory truth is footprint (phys_footprint), because xctrace exports no Allocations or VM Tracker table.</text>'
svg("proposed.svg", 800, 210, "The instruments eval harness",
    "round.py runs every scenario in a seeded order. run.py records each with xctrace while the app sends OTLP through a fault server to a collector, and samples footprint and the crash report. score.py aligns the records on sync signposts and pairs each OTel event with its truth.", body)
print(os.listdir(OUT))
