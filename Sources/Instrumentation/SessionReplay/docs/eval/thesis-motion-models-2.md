# Thesis: motion models, round 2

Written before round 2's scoring, after round 1 ([thesis-motion-models.md](thesis-motion-models.md)) was scored.

## Question

Does timing a tap transition only when the next frame follows the tap within 700 ms remove round 1's
regressions on the gap study's IceCubes and Ignite runs, and keep round 1's gains?

## Background

Round 1 (`fb5aa19d`) passed its smoothness, class, equivalence and time-sync rules on the 60
round-3 runs, with the pixel-diff guard still running. On the 20 gap-study runs, scored but not
deciding, `v1m` made tab switches worse, progress error +0.22 [+0.05, +0.42] and |lag| +341 ms on 20
events, and missed 9 of 10 IceCubes `search instances` events against 3 for `v1`. The cause: a record
can land soon after the tap, before the screen changes (a tab bar highlight), and the 700 ms guard only
applied to a gap that contains the tap. The next gap then swapped within 130 ms of the tap although its
frame came up to 3 s later, so the replay ran 450–550 ms ahead of the recording.

## Change

[`ad0e1df9`](https://github.com/williazz/opentelemetry-swift/commit/ad0e1df9) on
`dev/session-replay-viewer-motion`: `tapTransitionAnimator` re-times a gap only when its later frame
comes within 700 ms of the tap, whether or not the gap contains the tap. `touchScrollAnimator` is
unchanged.

## Arms

Paired on the same runs: **`v1`** (`af96b27a`) and **`v1m2`**, V1 with `--motion scroll,transition` at
`ad0e1df9`. All 80 runs decide: round 3's 60 `after` runs (Wikipedia, HackerNewsDemo, Wonderous) and
the gap study's 20 `c0` runs (IceCubes, Ignite). Round 1 exposed the gap runs' failures, so they are
not blind; round 3's are reused.

## Metrics

As round 1, from `eval/motion_audit.py` and `eval/motion_effects.py` at
[`95c2cf11`](https://github.com/williazz/opentelemetry-swift/commit/95c2cf11): per event, progress
error and |lag_ms|, paired `v1m2 − v1`, the median over events with a 95 % bootstrap CI resampling
runs (10,000 resamples, seed 47900); missed events per viewer. The pixel-diff guard is `motion_score.py`
`pixel_diff_motion`, `v1` against `--v1-label v1m2`, on the 60 round-3 runs.

## Decision rule

Recommend `scroll,transition` at `ad0e1df9` as V1's default, which Billy decides, if all hold over the
80 runs:
- **Smoothness:** pooled over targeted events, the progress-error effect's CI upper bound is below 0.
- **No class worse:** for each targeted class with at least 10 events, the progress-error effect's CI
  upper bound is at most +0.02.
- **Untargeted equivalence:** for each untargeted class with at least 10 events, the progress-error
  effect's CI lies within ±0.02.
- **Time sync:** for each targeted class with at least 10 events, the |lag_ms| effect's CI upper bound
  is at most +30 ms.
- **Misses:** in no class does `v1m2` miss more events than `v1`.
- **Pixel diff:** on each round-3 app, the `pixel_diff_motion` effect's CI lies within ±0.5 pp.

Otherwise keep the models opt-in and report which part failed.

## Expected answer

1. **The gap regressions go.** Tab switches on IceCubes and Ignite score within ±0.02 of `v1`, and
   `v1m2` misses no more `list-reload` events than `v1`.
2. **Round 1's gains hold.** On round-3 runs, nav-push, nav-pop, paging and tab effects stay within
   0.01 of round 1's, since their frames follow taps within 700 ms.
3. **Ignite's theme toggle stays worse**, progress error +0.02 to +0.1: the swap is shorter than its
   cross-fade. It is one class with 10 events, so it fails the class rule if its CI stays above +0.02.
