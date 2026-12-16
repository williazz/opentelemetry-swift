#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Strip and bar charts in the Okabe-Ito palette, as standalone SVG."""
import csv, math, os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "score"))
import stats

BLUE, ORANGE, SKY, VERM = "#0072B2", "#E69F00", "#56B4E9", "#D55E00"
STYLE = ("<style>.br{font:12px Inter,system-ui,sans-serif}.br .bt{fill:var(--text,#1e1e20)}"
         ".br .bm{fill:var(--muted-1,#6a6a6f)}.br .bg{stroke:var(--border-2,rgba(0,0,0,.11))}"
         ".br .bz{stroke:var(--text,#1e1e20);stroke-opacity:.5}"
         "@media (prefers-color-scheme:dark){:root:not([data-theme]) .br .bt{fill:#ebebec}}</style>")


def nice(lo, hi, n=6):
    span = hi - lo or 1
    step = 10 ** math.floor(math.log10(span / n))
    for m in (1, 2, 2.5, 5, 10):
        if span / (step * m) <= n:
            step *= m
            break
    return math.floor(lo / step) * step, math.ceil(hi / step) * step, step


def strip(path, title, desc, unit, rows, clip=None, digits=1):
    """rows: list of (label, values, color, shape). shape 'o' circle or 's' square."""
    W, L, R, RH, T = 860, 250, 250, 28, 38
    H = T + RH * len(rows) + 40
    allv = [v for _, vs, _, _ in rows for v in vs]
    if not allv:
        return
    lo, hi = min(allv + [0]), max(allv + [0])
    if hi - lo < 1e-9:
        hi = lo + 1
    if clip:
        lo, hi = max(lo, clip[0]), min(hi, clip[1])
    lo, hi, step = nice(lo, hi)
    hi = hi if hi > lo else lo + step
    X = lambda v: L + (W - L - R) * (min(max(v, lo), hi) - lo) / (hi - lo)
    pid = "".join(ch for ch in os.path.basename(path) if ch.isalnum())
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" role="img" class="br" aria-labelledby="{pid}t {pid}d">',
           STYLE, f'<title id="{pid}t">{title}</title>', f'<desc id="{pid}d">{desc} Each dot is one pair (above 200 pairs, 200 evenly spaced quantiles); the tick is the p50 and the shaded bar its 95 % order-statistic confidence interval, also printed on the right as p50 [low to high].</desc>',
           '<rect width="100%" height="100%" fill="var(--card,#fff)"/>',
           f'<text class="bt" x="0" y="16" font-weight="600">{title}</text>']
    v = lo
    while v <= hi + 1e-9:
        out.append(f'<line class="{"bz" if abs(v) < 1e-9 else "bg"}" x1="{X(v):.1f}" x2="{X(v):.1f}" y1="{T - 6}" y2="{H - 30}"/>')
        out.append(f'<text class="bm" x="{X(v):.1f}" y="{H - 14}" text-anchor="middle">{v:g}</text>')
        v += step
    out.append(f'<text class="bm" x="{W - R + 24}" y="{H - 14}">{unit}</text>')
    for r, (label, values, color, shape) in enumerate(rows):
        y = T + RH * r + RH / 2
        out.append(f'<text class="bt" x="{L - 10}" y="{y + 4:.1f}" text-anchor="end">{label}</text>')
        if not values:
            out.append(f'<text class="bm" x="{L}" y="{y + 4:.1f}">no pairs</text>')
            continue
        s = stats.summary(values)
        med, clo, chi = s["p50"], s.get("ci_low"), s.get("ci_high")
        if clo is not None:
            out.append(f'<rect fill="{color}" opacity=".22" x="{X(clo):.1f}" y="{y - 7:.1f}" width="{max(X(chi) - X(clo), 2):.1f}" height="14" rx="3"/>')
        clipped = sum(val < lo or val > hi for val in values)
        shown = sorted(values)
        if len(shown) > 200:
            shown = [stats.percentile(shown, i / 199) for i in range(200)]
        for k, val in enumerate(shown):
            cy = y + ((k % 3) - 1) * 3
            if shape == "s":
                out.append(f'<rect fill="{color}" opacity=".75" x="{X(val) - 2.5:.1f}" y="{cy - 2.5:.1f}" width="5" height="5"/>')
            else:
                out.append(f'<circle fill="{color}" opacity=".75" cx="{X(val):.1f}" cy="{cy:.1f}" r="2.6"/>')
        out.append(f'<rect fill="var(--text,#1e1e20)" x="{X(med) - 1:.1f}" y="{y - 10:.1f}" width="2.4" height="20"/>')
        ci = f"[{clo:.{digits}f} to {chi:.{digits}f}]" if clo is not None else "(no CI)"
        extra = f", {clipped} off axis" if clipped else ""
        out.append(f'<text class="bm" x="{W - 2}" y="{y + 4:.1f}" text-anchor="end">{med:.{digits}f} {ci} n={len(values)}{extra}</text>')
    out.append("</svg>")
    open(path, "w").write("\n".join(out))


def bars(path, title, desc, unit, rows, digits=2):
    """rows: (label, value, lo, hi, color) for proportions or counts; whisker = CI."""
    W, L, R, RH, T = 800, 260, 170, 26, 38
    H = T + RH * len(rows) + 40
    hi = max(r[3] if r[3] is not None else r[1] for r in rows) or 1
    _, hi, step = nice(0, hi)
    X = lambda v: L + (W - L - R) * v / hi
    pid = "".join(ch for ch in os.path.basename(path) if ch.isalnum())
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" role="img" class="br" aria-labelledby="{pid}t {pid}d">',
           STYLE, f'<title id="{pid}t">{title}</title>', f'<desc id="{pid}d">{desc}</desc>',
           '<rect width="100%" height="100%" fill="var(--card,#fff)"/>',
           f'<text class="bt" x="0" y="16" font-weight="600">{title}</text>']
    v = 0
    while v <= hi + 1e-9:
        out.append(f'<line class="bg" x1="{X(v):.1f}" x2="{X(v):.1f}" y1="{T - 6}" y2="{H - 30}"/><text class="bm" x="{X(v):.1f}" y="{H - 14}" text-anchor="middle">{v:g}</text>')
        v += step
    out.append(f'<text class="bm" x="{W - R + 24}" y="{H - 14}">{unit}</text>')
    for r, (label, val, clo, chi, color) in enumerate(rows):
        y = T + RH * r + RH / 2
        out.append(f'<text class="bt" x="{L - 10}" y="{y + 4:.1f}" text-anchor="end">{label}</text>')
        out.append(f'<rect fill="{color}" x="{L}" y="{y - 7:.1f}" width="{max(X(val) - L, 1):.1f}" height="14"/>')
        if clo is not None:
            out.append(f'<path stroke="var(--text,#1e1e20)" stroke-width="1.3" fill="none" d="M{X(clo):.1f} {y:.1f}H{X(chi):.1f}M{X(clo):.1f} {y - 4:.1f}v8M{X(chi):.1f} {y - 4:.1f}v8"/>')
        ci = f" [{clo:.{digits}f} to {chi:.{digits}f}]" if clo is not None else ""
        out.append(f'<text class="bm" x="{W - 2}" y="{y + 4:.1f}" text-anchor="end">{val:.{digits}f}{ci}</text>')
    out.append("</svg>")
    open(path, "w").write("\n".join(out))
