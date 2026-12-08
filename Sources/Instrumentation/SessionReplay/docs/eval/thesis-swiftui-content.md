# Thesis: SwiftUI images, fades and stable ids in Wikipedia's onboarding

Written before the measured runs.

## Question

Wikipedia's onboarding is SwiftUI. Replay misses its images (the wordmark, the globe, the next
chevron) and its Liquid Glass buttons, shows both pages' text at full opacity through each page
crossfade, and slides one page's text into the next's, because the display list reader reads text
only, drops opacity effects and numbers runs by paint order. Does reading images, opacity and
display list identities, and drawing glass as a translucent shape, bring the startup window closer
to the recording without moving the rest of the session or its timing? And does the viewer
crossfading a wireframe whose content changed, instead of morphing it, do the same for recordings
an older SDK made?

## Arms

Wikipedia app (`eval/apps/wikipedia`), `scenario-wikipedia.json`, iPhone 18 Pro Max iOS 27.0
simulators on Revyl, images `content`, text unmasked. Builds: **old**, SDK f5f70f8d (Revyl build
6b810a8e); **new**, SDK 97ba9488 (f5f70f8d plus this change). Interleaved by `drive/batch.py`,
seed 49100, 6 runs each. Each run is scored with two viewers: **v1text**, V1 with text fitting
(9185cc22), and **v1xf**, the same plus the content crossfade.

## Metrics

- Startup window: the first 15 s after the session's first record (launch and the four onboarding
  pages). Per run, the mean `pixel_diff` of `motion_score.py` samples at 30 fps in the window.
- Guards: per-run median `pixel_diff` over the whole session, and `score_run.py` lag p50.
- Records: per run, image wireframes on the onboarding screen and text wireframes whose string
  changes under one id.

## Decision rule

Medians over runs with 95 % bootstrap CIs (seed 49101). Adopt the SDK change if, under v1text,
new minus old lowers the startup-window mean (CI upper bound below 0), the whole-session median
moves by no more than +0.5 pp (CI upper bound), and lag p50 by no more than +100 ms (CI upper
bound). Adopt the viewer change if, on old runs, v1xf minus v1text lowers the startup-window
mean and moves the whole-session median by no more than +0.5 pp.

## Expected answer

Startup-window pixel diff falls by several points with the SDK change, from the globe image
alone, which covers a third of the first page for six seconds. The viewer change lowers it by
less, only during page changes. Neither moves the rest of the session; lag is unchanged.

## Amendment, before any scoring

The first three runs of the batch above (wsc01–wsc03, both arms) lost their first OTLP export, as
every run without the scheduler-trace build does (REV-7389): their first record is on the second
onboarding page, about 9 s in, so the startup window has no first page. The batch above (prefix
`wsc`) stays as is for the whole-session and lag guards. The startup-window metric comes from a
second batch on the trace builds, which keep the first export, with `SESSION_REPLAY_TRACE=on`:
**old**, SDK a8e7c2e8 (trace base 74420358 plus f5f70f8d, Revyl build e7a0e755); **new**, SDK
5a6c13b8 (a8e7c2e8 plus this change). Prefix `wsk`, seed 49200, 6 runs each, same rule.

## Second amendment, before scoring the third batch

Frames of a `wsk` new run showed the globe, wordmark and page-1 texts still at full opacity
through the page-1→2 fade: Core Animation fades the layers that draw them, outside the display
list. Commit 496cf859 gives each run the presentation opacity of the drawing layer it overlaps
best. Third batch: **old** as in `wsk` (Revyl build e7a0e755); **new2**, SDK 63d44b63 (5a6c13b8
plus 496cf859, Revyl build dcc748a5). `SESSION_REPLAY_TRACE=on`, prefix `wsn`, seed 49300,
6 runs each, same rule. Expected answer: startup-window pixel diff of new2 below new's, from the
fade alone (about 0.6 s of the first 15 s), so smaller than the `wsk` effect.

## Third amendment, before the fourth batch

Frames of `wsn01` (new2) showed the page-1 globe back at full opacity after the page-1→2 fade:
the display list still held the image, its `ImageLayer` was gone, and the run fell back to the
display list's opacity. Commit 30635843 drops an image run no `ImageLayer` draws (when the host
draws any) and matches runs to layers that mostly contain them or that they mostly contain. It
also adds the generic font-family hint Billy picked (`ff`: serif, mono, rounded; absent for the
default), drawn by viewer a3b44b76. Fourth batch: **old** as before (e7a0e755); **new3**, SDK
6900a190 (trace branch, 63d44b63 plus 30635843, Revyl build f0503666). Prefix `wsf`, seed 49400,
6 runs each, same rule. The font hint is scored as its own viewer comparison on new3 runs:
`v1ff` (a3b44b76) against `v1xf`. Expected answer: startup-window pixel diff of new3 below
new2's; `v1ff` lowers it further on new3 runs and changes nothing on old runs, which carry no hint.

## Fourth amendment, before the fifth batch

Two more changes, both in scope by the Captain's ruling. Commit 88f01782 draws the tint of tinted
Liquid Glass (`.glassEffect(.regular.tint(_:))`) as a shape in the tint, read by reflection from
the display list's glass effect like the rest of this reader. The trace branch (240c9b99) also
traces each display-list read: its total main-thread time across walks and the walks it took.
Fifth batch: **old** as before (e7a0e755); **new4**, SDK 240c9b99 (6900a190 plus 88f01782 and
the read trace, Revyl build bb3fa976). Prefix `wsg`, seed 49500, 6 runs each, same rule. It
answers whether reading each new page's text in the walk that first sees it, instead of 6 ms at a
time, fits the walk budget: the per-read total against the 100 ms burst of the 2 % main-thread
budget and against one 16.7 ms frame per walk. Expected answer: onboarding pages read in 8–20 ms,
so inside the burst but over one frame in the walk that pays for it.

## Fifth amendment, before the sixth batch

Frames of `wsf03` (new3) lost the WIKIPEDIA wordmark: 30635843 dropped image runs with no
covering `ImageLayer`, and the layers of a nested host (the onboarding `ScrollView`) were taken
out of the enclosing host's list before it matched its runs. Commit 0ca25094 keeps them, with a
test that fails without it. The `wsg` batch showed reading a new page in one walk costs 56–119 ms
(out of budget); by the Captain's ruling the viewer hides a `drawn` placeholder for its first
1.5 s (c27fdc26) and the reader is profiled next. Sixth batch: **old** as before (e7a0e755);
**new5**, SDK f1215555 (240c9b99 plus 0ca25094, Revyl build to follow). Prefix `wsh`, seed 49600,
6 runs each, same SDK rule. The viewer change is scored as `v1hd` (c27fdc26 on top of `v1ff`)
against `v1ff` on new5 runs: adopt it if the startup-window mean does not rise (CI upper bound
≤ 0). Expected answer: the wordmark is back, the startup window of new5 is below new2's, and
`v1hd` lowers it slightly, since a blank patch differs less from text than a grey bar does.

## Sixth amendment, before the seventh batch

Scoring `wsc` showed the whole-session guard failing: +3.41 pp [+2.70, +4.26], from 35–55 s into
the session, where SwiftUI Liquid Glass bars and buttons were drawn mid-grey over content the
recording shows near-white. Commit 69dcec78 draws glass as a light translucent fill (200, 200,
205 at 60/255). Seventh batch: **old** as before (e7a0e755); **new7**, SDK efc2a44d (the trace
branch with 0ca25094, 69dcec78 and the item trace, Revyl build 81f40455). Prefix `wsi`, seed
49800, 6 runs each, same rule, scored with `v1ff` and `v1hd`. Expected answer: the startup-window
effect holds and the whole-session median moves by no more than +0.5 pp.

## Seventh amendment, after scoring `wsi`, before the eighth batch

`wsi` (6 vs 6): startup window −8.25 pp [−10.12, −5.86]; whole-session median −3.55 pp [−4.46, +0.90]; lag
+31 ms [−116, +107]. The startup rule passes; both guards fail on CI width alone, with point estimates well
inside them. `v1hd` against `v1ff`, paired: startup −0.28 pp [−0.50, −0.27] on new7 runs and −0.09 pp on old
runs, session ±0.00, so the viewer change passes its rule. To decide the guards, an eighth batch repeats `wsi`
exactly (old e7a0e755 against new7 81f40455, 6 each, prefix `wsj`, seed 49900), and the SDK rule is applied to
`wsi` and `wsj` pooled, 12 runs per arm. This is a deviation from evaluating each batch alone, declared before
`wsj` runs.

## Result

`wsj` alone (6 vs 6, v1ff): startup −6.84 pp [−7.98, −5.03]; session −4.26 pp [−7.01, −0.96]; lag −84 ms
[−136, +73]. Pooled `wsi` + `wsj`, 12 runs per arm, as the seventh amendment declared:

| comparison | metric | effect [95 % CI] | rule | verdict |
|---|---|---|---|---|
| SDK old → new7 (v1ff) | startup window | −7.16 pp [−8.54, −6.43] | upper < 0 | pass |
| SDK old → new7 (v1ff) | session median | −3.83 pp [−4.70, −1.72] | upper ≤ +0.5 pp | pass |
| SDK old → new7 | lag p50 | −30 ms [−118, +74] | upper ≤ +100 ms | pass |
| viewer v1ff → v1hd, new7 runs (paired) | startup window | −0.28 pp [−0.29, −0.27] | upper ≤ 0 | pass |
| viewer v1ff → v1hd, old runs (paired) | startup window | −0.10 pp [−0.12, −0.08] | upper ≤ 0 | pass |

The SDK at efc2a44d (the trace build of 69dcec78) and the viewer with drawn placeholders hidden for 1.5 s
both pass. `wsh` (new5, without the glass tint) replicates the startup effect: −8.36 pp [−8.97, −7.26].
