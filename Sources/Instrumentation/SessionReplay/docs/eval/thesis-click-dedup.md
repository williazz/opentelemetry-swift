# Thesis: one click per tap with Interaction beside replay

Written before the measured runs.

## Question

With session replay and the Interaction instrumentation (`dev/interaction-taps` 40b1b951) both installed, does
replay observing touches through Interaction's public `UIEventHook`, and leaving click events to Interaction while it
records, give exactly one click event per tap, with no change to replay's touch records or fidelity?

## Arms

HackerNewsDemo, `drive/scenario.json`, iPhone 18 Pro Max iOS 27.0 simulators on Revyl, `SESSION_REPLAY_TOUCHES=on`.
Builds: **old**, `dev/session-replay-interaction-taps-base` 03f2b965 (8df1b284 merged with 40b1b951, replay's own
`UIGestureRecognizer`); **new**, `dev/session-replay-interaction-taps` 264a9dfe (the same plus replay on `UIEventHook`).
`INTERACTION_TAPS=on` launches Interaction beside replay. Cells, interleaved by `drive/batch.py`, seed 49000:
old-on 4, new-on 6, old-off 6, new-off 6.

## Metrics

- Click events per run by scope (`count_clicks.py`), and pairs of clicks under 300 ms apart.
- Replay touch records: `tch` samples per run by phase.
- Fidelity: `motion_score.py --viewer v1`, per-run median `pixel_diff_still` and `pixel_diff_motion`, and
  `score_run.py` lag p50.

## Decision rule

Adopt the change if:
- new-on runs carry only Interaction's clicks, as many as old-off runs carry replay clicks, and no pair under 300 ms;
  old-on shows the duplication (replay's and Interaction's clicks for the same taps);
- new-off runs carry replay's clicks as old-off does (same median count);
- touch records: new-off median `tch` down and up counts equal old-off's;
- fidelity, new-off minus old-off, 95 % bootstrap CI over runs (seed 47900): pixel diffs within ±0.5 pp,
  lag p50 within ±100 ms.

## Expected answer

Exact click counts as above; touch counts equal; fidelity within noise, since sampling and coordinates are unchanged.
