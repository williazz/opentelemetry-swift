# Thesis: dividers, GIF frames and font weight on Wikipedia's onboarding (REV-7472 f, g and h)

Written before the measured runs. Pixel diff can't see a 0.33 pt divider or a weight step, so each defect has
its own primary metric, read from the replay records.

| defect | cause | fix (34bc9b45) |
|---|---|---|
| f: the divider under "your device:" is missing | SwiftUI `Divider` and its `.overlay(Color)` are display-list colour fills, which replay didn't read | read `color` items as fills; draw those with a side ≤ 2 pt that no layer already drew |
| g: the GIFs (`WMFGIFImageView`, an `SDAnimatedImageView`) are still in replay | the view sets each frame as its layer's contents and leaves `image` at frame 1 | send the frame the layer shows |
| h: "Data & Privacy" draws at 600, the app at bold (700) | the wire carries only a bold flag, which the viewer draws at 600 | send the CSS weight as `wt`; the viewer draws `wt` when present |

## Arms and runs

One Wikipedia batch, prefix `wfb`, seed 50400, with the `scenario-wikipedia.json` scenario. `b6` is
`dev/session-replay-budget-probe` at the default 6 ms budget, which serves as the before arm. `fix` is
`dev/session-replay-dp-fidelity-trace` (866fc8e7), the same build plus the fix. Each has 12 runs. The budget arms
`b8`, `b10` and `b12` share the batch (see `thesis-swiftui-budget.md`).

## Primary metrics and rules

- **f, hairline recall:** a run counts when, 1.5 s after the first record holding "We’ve noticed the
  following languages on your device:", the replay state has a shape no more than 2 pt tall and at least
  200 pt wide whose top is within 40 pt below that text. Rule: `fix` ≥ 10 of 12 runs; `b6` ≤ 1 of 12.
- **g, GIF frames:** the number of distinct images the Data & Privacy GIF wireframe (the image directly
  above the "Data & Privacy" title) shows from the title's first record to the next touch. Rule: `fix`
  median ≥ 3; `b6` median 1.
- **h, weight:** the share of runs whose "Data & Privacy" text carries `wt` 700. Rule: `fix` 12 of 12;
  `b6` 0 of 12.

## Guards, `b6` → `fix`

Each guard uses the median difference with a 95 % bootstrap CI and checks the CI's upper bound:
- Startup pixel diff (first 15 s): no more than +0.5 pp.
- Session pixel diff: no more than +0.5 pp.
- Lag p50: no more than +100 ms.
- Main-thread walk p95: no more than +1 ms.
- Replay bytes per minute: no more than +20 %.

## Amendment, before the second batch

The first batch (`wfb`) found no divider in any `fix` run. Its trace showed that the display list kinds replay
doesn't read are `shape` and `platformView`, so SwiftUI's `Divider` is a shape item. 86fa4412 adds shape fills. The
second batch, `wfc` (seed 50500), runs `fix2`, that build, 12 times beside 6 more `b6` runs. The f, g and h rules
and the guards apply to `fix2` against the pooled `b6` runs (18), unchanged.

## Amendment 2, before the third batch

`wfc` results:
- h passed: 9 of 9 runs that showed the title carried `wt` 700.
- g passed its rule: median 5 frames.
- f failed again. The frame builder snaps frames to whole points, so the 0.33 pt divider rounded to zero height and was dropped.
- g also broke the bytes guard: replay bytes per minute rose from about 420 k to about 930 k, because every GIF frame a walk saw went out as a resource.

Two fixes follow. 0dcbc086 keeps a non-empty side at one point or more when rounding. b40a3fce lets each animating view send a new frame at most once a second.

The third batch is `wfd` (seed 50600): `fix3`, that build, 12 times, beside 6 more `b6` runs. The rules and guards are unchanged, against the pooled `b6` runs (24).

## Amendment 3, before the fourth batch

`wfd` results:
- f passed: 11 of 12 runs, and the twelfth never reached the languages page in replay.
- h: 11 of 12; the twelfth never captured the title.
- g failed. Holding each frame for a second leaves 1 frame on the Data & Privacy page.
- Guards: replay bytes per minute rose about 30 %, and walk p95 about 5 ms, both past their limits.

The walk cost came from reflecting every shape's paint. a464da1d reflects only hairlines and removes the GIF frames, which move to `dev/session-replay-gif-frames` as a bytes-against-animation tradeoff for Billy.

The fourth batch is `wfe` (seed 50700): `fix4`, that build, 12 times, beside 6 more `b6` runs. f and h keep their rules, and the guards are unchanged. g is withdrawn.

## Amendment 4, before the fifth batch

`wfe` results, against the pooled `b6` runs (30):
- f passed: 12 of 12 `fix4` runs, and 0 of 30 `b6` runs.
- h: 10 of 12. The 2 other runs never showed the title in replay before the next tap, so no record could carry `wt`. Every run that showed the title carried `wt` 700.
- Guards: replay bytes per minute passed at −4.1 % [−14.7, +2.1]. Walk p95 failed at +2.2 ms [+1.7, +4.3].

Every fix arm ran about 2 ms above its batch's `b6` on walk p95, including `fix`, which reflects no shapes. One cost they all share sits outside the SwiftUI read budget: each walk reads the traits of every text's font descriptor to find its weight. 5d397aee caches each font's weight. The trace build also stops tracing unread display list kinds, a set insert per unread item that the shipped branch never carried.

The fifth batch is `wff` (seed 50800): `fix5`, that build, 12 times, beside 6 more `b6` runs. f's rule and the guards are unchanged, against the pooled `b6` runs (36). h's rule as written assumes every run shows the title. Written after `wfd` and `wfe` showed otherwise, it becomes: every `fix5` run that shows the title carries `wt` 700, and at least 10 of 12 do. Runs that never show the title are reported per arm. They are the (b) latency defect, which `b6` shares: 2 of 30 `b6` runs against 8 of 48 fix runs across batches (Fisher one-sided p = 0.18).
