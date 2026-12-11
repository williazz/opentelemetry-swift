# Thesis: MAUI's window overlay as a drawn placeholder (dotnetconf)

Written and committed before any run it governs.

## Defect and cause

On main f9fb0163, the .NET Conf app (dotnetconf, .NET MAUI) replays as solid grey. REVL-49673's three
re-baseline runs fell from 1.0 to 0 on text recall and from 0.99 to 0 on screen agreement. Every
snapshot ends with a full-window `{"k":"i","f":[0,0,440,956],"lb":"drawn"}` with no image.

A view dump of the dotnetconf build on a Revyl Mac (iPhone 18 Pro, iOS 27.2) names that view
`Microsoft_Maui_WindowOverlay_OverlayGraphicsView`, a `PlatformGraphicsView` subclass. It has the window's
frame, a `backgroundColor` of white at alpha 0, user interaction off, and no subviews. MAUI adds it above
the root view controller's view on every window to draw diagnostics adorners
([WindowOverlay.iOS.cs](https://github.com/dotnet/maui/blob/e7c2ed9e0bfade2abf691d4b355f7551174e0c79/src/Core/src/WindowOverlay/WindowOverlay.iOS.cs#L48-L53):
"Make the canvas view transparent", "Add the passthrough view to the front of the stack"). It overrides
`draw(_:)`, so since 96072e22 (logs-only drawn views) it goes out as a `drawn` placeholder. The viewer
paints that placeholder #e5e5ea after 1.5 s, over the whole app.

## Change

A view whose class is `Microsoft_Maui_WindowOverlay_OverlayGraphicsView` is not sent as `drawn`. Its
subviews, if any, are walked as before. No other class changes: `PlatformGraphicsView` itself backs MAUI's
`GraphicsView` and shapes, which are real content. No wire change.

## Arms

| Arm | SDK | Builds |
|---|---|---|
| B1 | `dev/session-replay` dd479d29, traced by eval-ci | dotnetconf and Pixy, built once on dd479d29 |
| B2 | dd479d29 | the same builds as B1, separate runs |
| N | `dev/session-replay-maui-overlay` at this file's commit, traced | dotnetconf and Pixy, built on N |

Apps are built by eval-ci (`dev/session-replay-eval-ci` 007878c3: `apply.sh`, `revyl build`, the traced
SDK branch). Every run is scored by eval-ci's `score_run.py` and `motion_score.py --viewer v1` with viewer
`dev/session-replay-viewer` 7c2a14d4.

## Runs

- **dotnetconf**: scenario `dotnetconf-v1`, 10 runs per arm, B1, B2 and N interleaved by `drive/batch.py`,
  seed 51741.
- **Pixy**: scenario `pixy-v1`, 10 runs per arm, interleaved, seed 51742.
- **Coverage app**, the fix-3 bitmaps tour `cb3` of `thesis-coverage-bitmaps.md`:
  `dev/session-replay-coverage-mauib` 53a3bf69 (dd479d29 + `dev/session-replay-coverage-app` eb101dc2) as
  `cb`, and `dev/session-replay-coverage-mauin` 5118572c (the same + this fix) as `cn`, both built on one
  Mac with Xcode 27.2, Release, simulator. 10 runs per arm, content arm, interleaved, seed 51743. Scored
  by `score_coverage.py` and `compare_fix.py` at eb101dc2 with viewer 7c2a14d4.
- **Same-Mac benchmark**: `WalkBenchmarkTests`, dd479d29 against 9a31d64a (the fix), 10 alternations on
  one Revyl Mac and simulator.
- One Revyl session or build at a time (the #9122 hold), Mac included.
- **Re-runs**: a run that fails, or whose recording never leaves its launch screen (fewer than 2 distinct
  known screen labels in `frames.csv`, or known labels on under 30 % of its samples), is found by that
  rule blind to arm and re-run in its arm. Infra retries are counted per arm.

## Metrics

Effects are new median minus base median over runs, with 95 % percentile bootstrap CIs (10,000
resamples of runs within each arm).

- **Primary**: dotnetconf text recall per run (`summary.json` `per_screen.all.text_recall.p50`), N − B1.
- **A/A**: every statistic below also as B2 − B1.
- **Per-screen guard** (dotnetconf and Pixy): per run and screen, the mean `motion-v1.csv` pixel diff over
  samples whose nearest `frames.csv` row within 250 ms carries that screen's `video_label`. A frame counts
  only in a run that reached the screen (at least 3 `frames.csv` samples with its label). A screen needs 3
  runs per arm that reach it.
- **Lag guard**: `summary.json` lag p50 per run.
- **Coverage guard**: `compare_fix.py --primary UIView.draw,CALayer.contents,UIGraphicsImageRenderer,UIBezierPath`
  (the drawn-view regions) and its guard over every other region, `cn` − `cb`.
- **Benchmark**: mean walk ms ratio, fix over base, with its bootstrap CI (`bench_wmd.sh`).
- Reported only: bytes per minute, main-thread ms per minute, screen agreement, the pixel diffs.

## Decision rule

Merge onto `dev/session-replay` if all hold:

1. Primary: N − B1 dotnetconf text recall CI lower bound above 0.
2. Each gated screen of dotnetconf and Pixy: N − B1 CI upper bound ≤ +0.5 pp. A screen whose B2 − B1 CI
   upper bound exceeds +0.5 pp is reported only.
3. Each app's lag p50: N − B1 CI upper bound ≤ +100 ms, unless its B2 − B1 CI upper bound exceeds +100 ms.
4. Coverage: drawn-view regions and the other regions each with CI upper bound ≤ +0.5 pp.
5. Benchmark: not (ratio above 1.10 and CI excluding 1).

The reported-only list comes from this round's A/A and is stated with the result. Nothing in this file
changes after the first measured run.

## Predictions

dotnetconf text recall returns to about 1.0 in N and stays near 0 in B1 and B2; its per-screen pixel diffs
fall. Pixy, the coverage app and the benchmark do not move: neither app has the class, and the check costs
one class-name comparison per self-painting view.

## Captain ruling, post hoc (2026-12-11 00:13Z)

Added after round mo1; the preregistered text above is unchanged. Rule 2 failed on dotnetconf (six screens) and on Pixy
`timeline`. The Captain ruled both structural:

- The dotnetconf per-screen guard is invalid as preregistered: against a base that replays one blank sheet it measures
  pixelmatch's bias toward grey, not regressions. A regression fix's reference is last-known-good (run-level motion pixel
  diff against c614f6f2, with text recall and screen agreement). Its per-screen numbers are reported only.
- Pixy `timeline` at 6 reaching runs per arm cannot test a 0.5 pp bar; accepted on wire evidence that the change never
  fires on Pixy.

Evidence and the offline check are in [results-maui-overlay.md](results-maui-overlay.md).
