# Thesis: stretchable layer images as their nine regions (Bluewallet)

Written and committed before any run it governs.

## Defect and cause

REVL-49673 measured Bluewallet (React Native 0.88.1, Fabric) at motion pixel diff 0.046 on c614f6f2 and 0.258 on main
f9fb0163; the currency screen 0.11 → 0.32, the language screen 0.09 → 0.29. Each list row ships a `drawn` image over
its full frame (408 × 49 pt) whose resource is a 1 × 2 or 1 × 1 PNG: a transparent pixel over a 60 %-alpha grey one,
or one transparent pixel. The viewer stretches it over the row, painting a grey band.

A layer dump of the Bluewallet build on a Revyl Mac (iPhone 18 Pro, iOS 27.2) shows these are unnamed `CALayer`s
under `RCTViewComponentView` with `contentsCenter` set (for example [0.444 0.400 0.111 0.100]), gravity `resize` and
scale 3: React Native's border layer, which draws a non-uniform border from a minimal image with cap insets
([RCTViewComponentView.mm](https://github.com/facebook/react-native/blob/v0.88.1/packages/react-native/React/Fabric/Mounting/ComponentViews/View/RCTViewComponentView.mm#L880-L899):
"layer.contentsCenter = contentsCenter"). CALayer draws such an image's corners at their size and stretches its edges
along one axis; the SDK sent it as one image stretched as a whole. A 1 × 1 transparent image is a row with no border.

## Change

`dev/session-replay-nine-slice` (a1ae95be, on `dev/session-replay` 7321b67c):

- A layer whose `contents` image has a non-unit `contentsCenter`, `resize` gravity and a full `contentsRect`, under
  `images: .content` and no mask, is sent as up to nine `drawn` image wireframes, one per region, each over the frame
  CALayer draws that region in. Fully transparent regions are not sent.
- A `contents` image that is fully transparent (images up to 256 × 256 pixels are read; larger ones count as
  visible) sends nothing, on any privacy setting.
- Everything else is unchanged, including the single placeholder under placeholder privacy. No wire or viewer change:
  every viewer already stretches an image to its frame.

## Arms

| Arm | SDK | Builds |
|---|---|---|
| B1 | `dev/session-replay` 7321b67c, traced by eval-ci | Bluewallet and Pixy, built once on 7321b67c |
| B2 | 7321b67c | the same builds as B1, separate runs |
| N | this file's commit on `dev/session-replay-nine-slice`, traced | Bluewallet and Pixy, built on N |

Apps are built by eval-ci (`dev/session-replay-eval-ci` 007878c3) and scored by its `score_run.py` and
`motion_score.py --viewer v1` with viewer `dev/session-replay-viewer` 7c2a14d4.

## Runs

- **Bluewallet**: scenario `bluewallet-v1`, 10 runs per arm, B1, B2 and N interleaved by `drive/batch.py`, seed 51751.
- **Pixy**: scenario `pixy-v1`, 10 runs per arm, interleaved, seed 51752.
- **Coverage app**, tour `cb3` of `thesis-coverage-bitmaps.md`: `dev/session-replay-coverage-nsb` 5d47685f (7321b67c +
  `dev/session-replay-coverage-app` eb101dc2) as `cb` and `dev/session-replay-coverage-nsn` 77f38fa0 (the same + the fix)
  as `cn`, built on one Mac with Xcode 27.2, Release, simulator. 10 runs per arm, content arm, interleaved, seed 51753,
  scored by `score_coverage.py` and `compare_fix.py` at eb101dc2 with viewer 7c2a14d4.
- **Same-Mac benchmark**: `WalkBenchmarkTests`, 7321b67c against a1ae95be, 10 alternations on one Revyl Mac and simulator.
- One Revyl session or build at a time (the #9122 hold), Mac included.
- **Re-runs**: a run that fails, or whose recording never leaves its launch screen (fewer than 2 distinct known screen
  labels in `frames.csv`, or known labels on under 30 % of its samples), is found by that rule blind to arm and re-run
  in its arm. Infra retries are counted per arm.

## Metrics

Effects are new median minus base median over runs (a ratio for bytes), with 95 % percentile bootstrap CIs (10,000
resamples of runs within each arm). Every statistic is also computed as B2 − B1, the round's A/A.

- **Primary**: Bluewallet motion pixel diff per run (`motion-v1.json` `pixel_diff_motion`), N − B1.
- **Per-screen guard** (Bluewallet and Pixy): per run and screen, the mean `motion-v1.csv` pixel diff over samples whose
  nearest `frames.csv` row within 250 ms carries that screen's `video_label`, counted only in a run that reached the
  screen (at least 3 `frames.csv` samples with its label). A screen needs 3 runs per arm that reach it.
- **Lag guard**: `summary.json` lag p50 per run.
- **Bytes guard**: replay bytes per minute per run: the summed length of `session.replay.*` log bodies over the span
  from the first to the last such record.
- **Coverage guard**: `compare_fix.py --primary UIView.draw,CALayer.contents,UIGraphicsImageRenderer,UIBezierPath` (the
  drawn-view regions) and its guard over every other region, `cn` − `cb`.
- **Benchmark**: mean walk ms ratio, fix over base, with its bootstrap CI (`bench_wmd.sh`).
- Reported only: text recall, screen agreement, still pixel diff.

## Decision rule

Merge onto `dev/session-replay` if all hold:

1. Primary: N − B1 Bluewallet motion pixel diff CI upper bound below 0.
2. Each gated screen of Bluewallet and Pixy: N − B1 CI upper bound ≤ +0.5 pp. A screen whose B2 − B1 CI upper bound
   exceeds +0.5 pp, or that lacks 3 reaching runs in an arm, is reported only.
3. Each app's lag p50: N − B1 CI upper bound ≤ +100 ms, unless its B2 − B1 CI upper bound exceeds +100 ms.
4. Each app's bytes per minute: N / B1 median ratio ≤ 1.20.
5. Coverage: drawn-view regions and the other regions each with CI upper bound ≤ +0.5 pp.
6. Benchmark: not (ratio above 1.10 and CI excluding 1).

Nothing in this file changes after the first measured run.

## Predictions

Bluewallet motion pixel diff falls toward its c614f6f2 level (about 0.05): the currency and language rows lose their
grey bands and keep a hairline divider. Pixy, whose React Native views also carry border layers, does not rise; the
coverage app and the benchmark do not move.
