# Thesis: rrweb 2.4.0 record against a minimal own DOM capture for web views

Preregistered before the first measured run. Pilot runs (label `pilot`, kept outside the repo
under `~/.capy/work/pilot*`) shaped the harness and are excluded from every claim.

## Research question

For web content shown in an iOS WKWebView, which recorder should session replay ship:
rrweb 2.4.0 `record` or `own-capture.js` (a minimal DOM capture written for this benchmark)?
We compare replay fidelity, bytes per minute and page main-thread cost.

## Arms

- `own`: `own-capture.js`, replayed by `own-replay.js` into a sandboxed iframe without scripts.
- `rrweb`: `@rrweb/record` 2.4.0 with `recordCrossOriginIframes: true`,
  `sampling: { scroll: 100, input: 'last', mousemove: false }`, `maskAllInputs: false`, no text
  masking; replayed by `@rrweb/replay` 2.4.0 `Replayer` (`pause(t)`, `mouseTail: false`).
- `rrweb-masked`: as `rrweb` plus `maskTextSelector: '*'`, `maskAllInputs: true`,
  `blockSelector: 'img,video,picture,canvas,svg image'`. Bytes and cost only.
- `off`: no recorder. Cost baseline.

Every arm loads `meter.js` first through `page.addInitScript`, so arms differ only by recorder.

## Pages and workload

| page | URL |
| --- | --- |
| voyager | https://vger.app/posts/lemmy.zip/all (Ionic/Capacitor; opens a post) |
| wikipedia | https://en.m.wikipedia.org/wiki/World_Wide_Web (long article; toggles a section) |
| hackernews | https://news.ycombinator.com/ (types into the footer search) |
| mdn | https://developer.mozilla.org/en-US/docs/Web/API/MutationObserver (opens a `<details>`) |
| github | https://github.com/rrweb-io/rrweb (opens the Code menu) |
| stress | local `pages/stress.html`: list mutating every 200 ms, CSS animation, form, srcdoc and cross-origin iframes, `insertRule` CSS-in-JS, constructed stylesheets, shadow DOM, canvas |

Each run: Playwright WebKit 1.65.2 (Linux), viewport 440x956, deviceScaleFactor 2, `isMobile`,
`hasTouch`, iOS 18.5 Safari UA. After `load`, a 30 s workload (`workloads.mjs`): scrolls of
+600, +1500, -900, +400, +2500 and -1200 px at 3, 6, 9, 16.5, 24 and 27 s, a tap at 12 s,
typing at 19.5 s where the page has a field. Live viewport screenshots at 1.5, 4.5, 7.5, 10.5,
13.5, 15, 18, 21, 22.5, 25.5, 28.5 and 30 s. Afterwards each `own` and `rrweb` run is replayed
in a fresh WebKit page at the same viewport and screenshotted at the same event times, 1.2 s after
each seek.

n = 10 runs per arm per page (runs 0-9), 240 runs. Order: for each run index, pages in a fixed
order, arms shuffled per (run, page) by mulberry32 seed 7115; three WebKit workers take jobs from
that queue. A run that fails to load is logged, excluded, and replaced by a run with index >= 10
from the same schedule.

## Metrics (per run)

- `fidelity`: pixelmatch (threshold 0.1, includeAA false, as `eval/pixel_diff.py` and
  `eval/motion_score.py`) share of differing pixels between live and replay screenshots, median
  over the 12 times. Lower is better.
- `raw_bytes_per_min`, `gzip_bytes_per_min` (gzip -6) of the JSON event array, per minute of
  page lifetime (navigation start to workload end); `snapshot_bytes` of the first full snapshot.
- `recorder_ms_per_min`, `longest_recorder_ms`: time inside recorder code, from wrappers installed
  before the recorder loads around the init call, MutationObserver callbacks, and event listeners,
  timers and rAF callbacks the recorder registers. Summed over the top frame and cross-origin
  frames. Patched page APIs (rrweb's and own's `insertRule` hooks) run unmetered in both arms.
- `long_frames`: rAF gaps > 50 ms in the top frame.

Statistics: p50 with a 95 % percentile bootstrap CI (10,000 resamples, seed 7115), per page and
pooled (pooled p50 over all runs, resampled within page).

## Decision rule

Let, over the six pages,

- Δfid = mean over pages of [p50 fidelity(rrweb) − p50 fidelity(own)], in percentage points
  (positive: own draws closer to live);
- Rbytes = geometric mean over pages of p50 gzip/min(own) ÷ p50 gzip/min(rrweb);
- Rcost = geometric mean over pages of p50 recorder ms/min(own) ÷ p50 recorder ms/min(rrweb);

each with a stratified bootstrap CI (resample runs within page and arm).

1. Pick **own** if Δfid ≥ 1 pp with its CI lower bound > 0, and Rbytes ≤ 1.25, and Rcost ≤ 1.25.
2. Else pick **own** only if it wins fidelity outright: on every page the rrweb − own p50
   difference has a CI lower bound > 0. The breached guardrail becomes follow-up work.
3. Otherwise pick **rrweb**.

Cost and bytes are guardrails, not goals: own winning them alone does not pick own.

## Predictions

Pilots (one run per arm per page) informed these.

1. Fidelity: rrweb's p50 is at or below own's on every page; Δfid lies in [−3, +0.5] pp. Both
   draw an empty box for canvas (sandboxed replay disables scripts, so `<canvas>` renders its
   fallback) and both miss the CSS animation phase.
2. Bytes: Rbytes in [0.6, 1.0]; own is smallest on text pages (MDN, HN) and close to rrweb on
   GitHub and Wikipedia, whose inlined CSS dominates both.
3. Cost: Rcost in [0.3, 0.8]; rrweb's longest task exceeds own's on GitHub and Voyager.
4. Long frames: each recorder's p50 long-frame count is within 3 of `off` on every page.
5. Masking: rrweb-masked gzip/min within 0.8-1.1x of rrweb on text pages and lower on Voyager.
6. Verdict: **rrweb** (rule 3), because own will not beat rrweb on fidelity by 1 pp.

## Own capture scope, fixed before measuring

Pilots found the first own capture failed HN (quirks mode: no doctype) and Voyager and MDN (open
shadow DOM and Stencil's adopted stylesheets). The measured version records the doctype, open
shadow roots (snapshot, `attachShadow`, observed by the same MutationObserver), and adopted
stylesheets deduplicated by sheet. It still skips same-origin and cross-origin iframe contents,
closed shadow roots, canvas pixels, `replace`/`replaceSync` edits to constructed sheets, and
media state.

## Caveats

Playwright WebKit on Linux proxies WKWebView on iOS: same engine family, different OS, fonts,
compositor and CPU. Three concurrent workers on 4 vCPUs add noise to cost; arms are interleaved so
the noise is shared. Live sites drift between runs; interleaving controls for it.
WebKit's `performance.now()` resolves to 1 ms here, so single-call times are quantized; sums over
hundreds of calls stay unbiased, but `longest_recorder_ms` is an integer.
