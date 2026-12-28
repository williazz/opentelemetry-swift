# Amendment: guard rule for the replay coverage fixes (REV-7480)

Written before any run it governs. It replaces the guard-app arms, metrics and rules 3–5 of
`thesis-coverage-gradients.md`, `thesis-coverage-paths.md`, `thesis-coverage-bitmaps.md`,
`thesis-coverage-text-fit.md` and `thesis-coverage-label-background.md`. Primaries, coverage-app
guards, leak checks and their thresholds are unchanged.

## Why

The first guard round for fix 1 (g1, n = 10 per arm) failed rules 3–5, and it stays reported as a
failure. Its Wikipedia arm was a null comparison (the new `gr` field appeared in 0 of 10 runs), yet it
also failed the pixel-diff bar (CI upper bound +0.78 pp) and the main-thread bar (+123 ms/min against
+89). At n = 10 the session-median statistics cannot pass even when nothing changed: a run's session
median depends on which screens it reached, and Swiftfin runs that never left the launch screen swung
it by tens of points.

## Amended guard rule

- **Runs**: 20 per arm per app, interleaved, in a fresh round. g1 is not extended.
- **Exclusion**: a run whose recording never leaves the launch screen (fewer than 2 distinct known
  video screen labels, or known labels on under 30 % of the scored samples) is dropped from its arm.
  Each round reports how many runs each arm lost. Excluded runs are not replaced.
- **Pixel diff, per screen**: each 30 fps motion sample (`motion_score.py --viewer v1`) takes the video
  screen label of the nearest scored sample within 250 ms; unlabelled samples are dropped. A run's
  value for a screen is its median sample pixel diff there. For each screen seen in at least 3 kept
  runs of each arm, the screen effect is the new median minus the base median; the app effect is the
  median of the screen effects.
- **Lag p50, main-thread ms per minute, bytes per minute**: per-run values, new median minus base
  median, over kept runs.
- **CIs**: 95 % percentile bootstrap, 10,000 resamples of runs with replacement within each arm, every
  statistic recomputed.
- **Thresholds, unchanged**: per-screen pixel diff CI upper bound ≤ +0.5 pp; lag p50 ≤ +100 ms;
  main-thread ≤ +10 % of the base median or +5 ms/min, whichever is larger.

The implementation is `Examples/SessionReplayPlayer/eval/coverage/guard_compare.py` at 537aa94c on
`dev/session-replay-coverage-app`.

## Calibration

Before fix 1's fresh round, one A/A round: Wikipedia, base build against itself, 20 runs per arm,
scored under this rule. If it passes every bar, the fix rounds run as planned: a fresh round for fix 1,
and one round each for fixes 2–5. If it fails a bar, that bar cannot be passed at this n, and no fix is
merged until the Captain rules on the A/A numbers.
