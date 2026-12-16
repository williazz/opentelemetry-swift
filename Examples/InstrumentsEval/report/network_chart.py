#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Draws one before run and one after run of `netflap` on a shared time axis, as SVG: the host's
path state, the connection type each span and HTTP span carries, and the `network.change` events.

  report/network_chart.py <before run dir> <after run dir> > netflap.svg
"""

import json
import os
import sys
from xml.sax.saxutils import escape

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "score"))
import network  # noqa: E402
import otlp  # noqa: E402

COLOURS = {"wired": "#0072B2", "unavailable": "#D55E00", None: "#BBBBBB"}
EVENT = "#E69F00"
WIDTH, LEFT, RIGHT, LANE = 980, 250, 20, 34
SECONDS = 65


def x(t_ns, start_ns):
    return LEFT + (t_ns - start_ns) / 1e9 / SECONDS * (WIDTH - LEFT - RIGHT)


def lane(out, y, label):
    out.append('<text x="%d" y="%d" font-size="12" text-anchor="end">%s</text>' % (LEFT - 8, y + 15, escape(label)))


def ticks(out, y, items, start, height=20):
    for t, value in items:
        colour = COLOURS.get(value, "#999999")
        out.append('<rect x="%.1f" y="%d" width="2" height="%d" fill="%s"/>' % (x(t, start), y, height, colour))


def draw(before_dir, after_dir):
    out = []
    y = 30
    for label, run_dir in (("before", before_dir), ("after", after_dir)):
        info = json.load(open(os.path.join(run_dir, "run.json")))
        start = info["record_started_ns"]
        timeline = network.truth_timeline(run_dir)
        spans = otlp.spans(run_dir)
        lane(out, y, "%s: host path (truth)" % label)
        for i, (at, state) in enumerate(timeline):
            end = timeline[i + 1][0] if i + 1 < len(timeline) else info["record_ended_ns"]
            out.append('<rect x="%.1f" y="%d" width="%.1f" height="20" fill="%s"/>'
                       % (x(at, start), y, max(x(end, start) - x(at, start), 0.5), COLOURS[state]))
        y += LANE
        lane(out, y, "%s: eval.tick span type" % label)
        ticks(out, y, [(s["start_ns"], s["attributes"].get("network.connection.type")) for s in spans
                       if s["name"] == "eval.tick"], start)
        y += LANE
        lane(out, y, "%s: HTTP span type" % label)
        ticks(out, y, [(s["start_ns"], s["attributes"].get("network.connection.type")) for s in spans
                       if "/eval/bytes" in str(s["attributes"].get("http.url") or s["attributes"].get("url.full") or "")],
              start)
        y += LANE
        lane(out, y, "%s: network.change" % label)
        events = [r for r in otlp.logs(run_dir) if r["event_name"] == "network.change"]
        for event in events:
            ex, ox = x(event["time_ns"], start), x(event["observed_ns"], start)
            colour = COLOURS.get(event["attributes"].get("network.connection.type"), "#999999")
            if ox - ex > 2:
                out.append('<line x1="%.1f" y1="%d" x2="%.1f" y2="%d" stroke="%s" stroke-dasharray="3,2"/>'
                           % (ex, y + 10, ox, y + 10, EVENT))
                out.append('<circle cx="%.1f" cy="%d" r="4" fill="white" stroke="%s"/>' % (ox, y + 10, EVENT))
            out.append('<path d="M%.1f %d l6 -10 l6 10 z" transform="translate(-6 0)" fill="%s" stroke="black" stroke-width="0.6"/>'
                       % (ex, y + 18, colour))
        if not events:
            out.append('<text x="%d" y="%d" font-size="11" fill="#555">none</text>' % (LEFT + 4, y + 15))
        y += LANE + 14
    axis_y = y
    for second in range(0, SECONDS, 5):
        px = LEFT + second / SECONDS * (WIDTH - LEFT - RIGHT)
        out.append('<line x1="%.1f" y1="20" x2="%.1f" y2="%d" stroke="#e5e5e5"/>' % (px, px, axis_y))
        out.append('<text x="%.1f" y="%d" font-size="11" text-anchor="middle">%d s</text>' % (px, axis_y + 14, second))
    legend_y = axis_y + 34
    items = [("rect", COLOURS["wired"], "wired"), ("rect", COLOURS["unavailable"], "unavailable"),
             ("rect", COLOURS[None], "attribute absent"), ("tri", EVENT, "network.change at its timestamp (fill: new type)"),
             ("circle", EVENT, "emitted later, after the rate limit")]
    lx = LEFT
    for index, (shape, colour, text) in enumerate(items):
        if index == 3:
            lx, legend_y = LEFT, legend_y + 22
        if shape == "rect":
            out.append('<rect x="%d" y="%d" width="12" height="12" fill="%s"/>' % (lx, legend_y - 10, colour))
        elif shape == "tri":
            out.append('<path d="M%d %d l6 -11 l6 11 z" fill="%s" stroke="black" stroke-width="0.6"/>' % (lx, legend_y + 2, colour))
        else:
            out.append('<circle cx="%d" cy="%d" r="5" fill="white" stroke="%s"/>' % (lx + 6, legend_y - 4, colour))
        out.append('<text x="%d" y="%d" font-size="12">%s</text>' % (lx + 18, legend_y, escape(text)))
        lx += 30 + 7 * len(text)
    height = legend_y + 16
    title = "netflap: connection type on every signal and network.change, one before run and one after run"
    desc = ("Two groups of four lanes on a 65-second axis. In each, the host path is wired (blue) with outages "
            "(vermilion) at 18-21 s, 24-25 s, a 250 ms flap from 28 s, and 44-46 s. Before: eval.tick spans carry no "
            "connection type (grey), HTTP spans always say unavailable, and there are no network.change events. After: "
            "spans and HTTP spans follow the path, and network.change events mark each isolated change, two changes "
            "of the flap, and the 46 s recovery, emitted about 2 s late after the rate limit.")
    return ('<svg xmlns="http://www.w3.org/2000/svg" role="img" viewBox="0 0 %d %d" width="%d" height="%d" '
            'font-family="-apple-system, Helvetica, Arial, sans-serif"><title>%s</title><desc>%s</desc>'
            '<rect width="100%%" height="100%%" fill="white"/>%s</svg>\n'
            % (WIDTH, height, WIDTH, height, escape(title), escape(desc), "".join(out)))


if __name__ == "__main__":
    sys.stdout.write(draw(sys.argv[1], sys.argv[2]))
