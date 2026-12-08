# rrweb 2.4.0 record against a minimal own DOM capture for web views

## TLDR

Pick **rrweb**: own capture drew closer to the live page by only +0.24 pp [0.15, 0.38] averaged over
six pages, short of the preregistered 1 pp bar, although it cost 0.49x [0.44, 0.56] of rrweb's
main-thread time and 0.87x [0.81, 0.94] of its gzip bytes. Both recorders replay ordinary pages
(Voyager, Wikipedia, Hacker News) pixel-identically at p50; the gaps sit in iframes, canvas, a
GitHub layout drift and an rrweb seek bug. Caveat: Playwright WebKit on Linux stands in for
WKWebView on iOS.

## Research question

Which recorder should session replay ship for WKWebView content: rrweb 2.4.0 `record`, or
`own-capture.js`, a 240-line DOM capture? Scope: Playwright 1.65.2 WebKit on Linux (4 vCPU cloud
VM), iPhone-like context (440x956, DPR 2, touch, iOS 18.5 Safari UA), five live pages fetched
2026-12-08 05:03-05:45 UTC plus one local stress page; n = 10 runs per arm per page, 240 runs.

## Thesis

Preregistered in [`thesis.md`](thesis.md), commit `e906167a`, committed 2026-12-08T05:03:19Z,
pushed 05:03:27Z; first measured run 05:03:33Z. Pilots ran before it and are excluded.

| Prediction | Result |
| --- | --- |
| rrweb fidelity p50 ≤ own on every page; Δfid in [−3, +0.5] pp | Wrong on GitHub and MDN (own better); Δfid +0.24 pp is in range |
| Rbytes in [0.6, 1.0] | 0.87 [0.81, 0.94] — held |
| Rcost in [0.3, 0.8] | 0.49 [0.44, 0.56] — held |
| rrweb's longest task above own's on GitHub and Voyager | Voyager held (+18 ms [9, 41]); GitHub +20 ms [−3, 75], CI spans 0 |
| Long frames within 3 of `off` per page | Held on every page |
| rrweb-masked gzip 0.8-1.1x rrweb on text pages, lower on Voyager | Held (HN 0.88x, MDN 0.97x, Voyager 0.96x) |
| Verdict rrweb | Held |

## Methodology

Harness and settings are in [`thesis.md`](thesis.md); code: [`bench.mjs`](bench.mjs) (runner,
replay, pixelmatch scoring), [`workloads.mjs`](workloads.mjs) (30 s scripted workload),
[`meter.js`](meter.js) (cost wrappers), [`own-capture.js`](own-capture.js),
[`own-replay.js`](own-replay.js), [`summarize.py`](summarize.py) (bootstrap and rule). Fidelity is
pixelmatch threshold 0.1, includeAA false (as `eval/pixel_diff.py`), the share of differing
pixels, median over 12 screenshots per run. Bytes are per minute of page lifetime (navigation to
workload end, about 35 s), so the first snapshot counts roughly twice. Every number is p50 with a
95 % percentile bootstrap CI (10,000 resamples); differences are rrweb p50 minus own p50.
Arms ran interleaved in a seeded shuffle (mulberry32, seed 7115), three WebKit workers. No run
failed to load; every workload step ran (no step errors in the log).

Confounds: own capture omits iframe contents, closed shadow roots, canvas, edits to constructed
sheets and media state, so part of its cost and byte advantage is missing features. Live pages
drifted (Voyager's feed changed between runs); interleaving shares that drift across arms.

## Results

Fidelity, % pixels differing (lower is better):

| page | own | rrweb | rrweb − own |
| --- | --- | --- | --- |
| voyager | 0.00 [0.00, 0.00] | 0.00 [0.00, 0.00] | 0.00 [0.00, 0.00] |
| wikipedia | 0.00 [0.00, 0.00] | 0.00 [0.00, 0.00] | 0.00 [0.00, 0.00] |
| hackernews | 0.00 [0.00, 0.00] | 0.00 [0.00, 0.00] | 0.00 [0.00, 0.00] |
| mdn | 0.07 [0.07, 0.07] | 0.29 [0.29, 0.29] | 0.22 [0.22, 0.22] |
| github | 2.35 [2.04, 2.60] | 3.85 [3.42, 4.55] | 1.50 [0.96, 2.30] |
| stress | 30.43 [30.39, 30.56] | 30.17 [30.16, 30.27] | −0.25 [−0.39, −0.16] |
| pooled | 0.04 [0.04, 0.04] | 0.14 [0.14, 0.14] | |

Gzip kB per minute:

| page | own | rrweb | rrweb − own |
| --- | --- | --- | --- |
| voyager | 419 [399, 486] | 507 [478, 594] | 88 [6, 182] |
| wikipedia | 335 [335, 497] | 358 [355, 556] | 22 [−139, 221] |
| hackernews | 24 [24, 24] | 25 [25, 25] | 0 [0, 1] |
| mdn | 148 [147, 148] | 214 [213, 214] | 66 [65, 67] |
| github | 944 [890, 954] | 933 [899, 988] | −11 [−51, 85] |
| stress | 29 [29, 29] | 36 [36, 36] | 7 [7, 7] |
| pooled | 240 [240, 242] | 284 [284, 285] | |

Recorder main-thread ms per minute:

| page | own | rrweb | rrweb − own |
| --- | --- | --- | --- |
| voyager | 277 [246, 326] | 621 [588, 725] | 344 [281, 459] |
| wikipedia | 86 [78, 144] | 178 [137, 265] | 91 [8, 181] |
| hackernews | 28 [24, 37] | 77 [69, 84] | 49 [36, 57] |
| mdn | 72 [63, 81] | 94 [79, 107] | 23 [4, 40] |
| github | 314 [275, 369] | 389 [348, 485] | 75 [16, 168] |
| stress | 79 [62, 106] | 268 [262, 341] | 189 [169, 254] |
| pooled | 84 [79, 107] | 265 [226, 277] | |

Longest recorder task, pooled: own 17 ms [16, 22], rrweb 41 ms [36, 48]. Raw JSON, pooled: own
1586 kB/min, rrweb 2222 kB/min; first snapshot 239 kB against 269 kB. rrweb-masked, pooled: 262
kB/min gzip [262, 265], 252 ms/min [211, 290]. Long frames (rAF gaps > 50 ms), pooled: off 25
[23, 26], own 26 [24, 27], rrweb 26 [24, 26]. Every metric, arm and page:
[`data/tables.md`](data/tables.md).

## Raw data

[`data/runs.csv`](data/runs.csv) (one row per run), [`data/runs-shots.csv`](data/runs-shots.csv)
(one row per screenshot), [`data/summary.json`](data/summary.json) (CIs and rule). Screenshots and
events stay on the bench machine under `~/.capy/work/measured/runs/`.

## Data analysis

### Decision rule: rrweb

Δfid = +0.24 pp [0.15, 0.38] (own closer), below the 1 pp bar, so rule 1 fails although both
guardrails pass (Rbytes 0.87, Rcost 0.49). Rule 2 fails: own does not win every page (ties on
three, loses the stress page). Rule 3 picks rrweb.

### The median hides rrweb's seek bug on MDN

Exploratory, not preregistered: mean per-screenshot diff is own 0.09 % against rrweb 4.42 % on MDN.
After the tap at 12 s, rrweb's replay shows the page about 650 px down at 13.5 and 15 s in 10/10
runs (25 % of pixels differ) although the recording holds a scroll to y = 0 at 12.2 s.
`Replayer.pause(t)` stepping forward from an earlier pause lands wrong; a fresh `pause(13578)`
lands at 0 (one run checked). Any scrubbing player seeks forward, so this is a real defect.

### Fidelity failures, own capture

- Iframes: same-origin `srcdoc` and cross-origin frames replay as empty boxes (by design).
- Canvas: replays without its pixels; the sandboxed frame runs no scripts, so `<canvas>` lays out
  as inline fallback and collapses, shifting everything below it 80 pt (stress page, both arms).
- Early Voyager frame: at 1.5 s the post placeholder backgrounds are missing (9.6 % mean at that
  shot against rrweb's 3.0 %); cause not isolated.
- Pilots showed what "minimal" must still cover: without the doctype HN replays in quirks mode
  (6.5 %); without open shadow roots and adopted stylesheets Voyager's Ionic UI replays unstyled
  (18-34 %) and MDN's web components break (14 %). The measured version has all three.

### Fidelity failures, rrweb

- Forward `pause(t)` misplaces document scroll (MDN, above).
- GitHub: replay drifts about 3 pt up late in the run and differs at text edges, worse than own
  (3.85 % against 2.35 %); own shows the same drift, smaller. Cause not isolated.
- Canvas collapses as for own (`recordCanvas` is off by default and the replay runs no scripts).
- MDN: the external-link icon in the ad's "Start Free" button is missing (the 0.29 % floor).
- rrweb draws same-origin and cross-origin iframes correctly, the stress page's one real win.

### Failures

None: 240 of 240 runs recorded and 120 of 120 replayed.

### Limitations

Playwright WebKit on Linux is a proxy for WKWebView on iOS: same engine family, different OS,
fonts, compositor and CPU, so absolute milliseconds will not transfer. `performance.now()`
resolves to 1 ms in this WebKit, which quantizes the longest-task metric. Patched page APIs
(`insertRule`, `attachShadow`) run unmetered in both arms. Three workers shared 4 vCPUs. Five live
pages and one synthetic page do not cover forms-heavy or canvas-heavy apps. Fidelity compares
still frames 1.2 s after each seek, not motion.

## Conclusion

Ship rrweb. Own capture is cheaper (half the main-thread time, 13 % fewer gzip bytes) but no more
faithful, and its parity holds only after adding doctype, shadow DOM and adopted-stylesheet
support; iframes and canvas would add more. Before shipping, work around rrweb's forward-seek
scroll bug (seek from the nearest full snapshot) and budget its 41 ms longest task.

Side-by-side PNGs (live | replay | pixelmatch diff), not committed, on the bench machine:
`~/.capy/work/sbs/{mdn-rrweb-0-4,github-rrweb-0-9,github-own-0-9,stress-own-0-6,stress-rrweb-0-6,voyager-own-0-0,voyager-own-0-5}.png`.
