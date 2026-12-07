# Thesis: replay starts its own session

Written before the measured runs.

## Question

Does starting a session when replay starts or resumes (`9d5ab544`, `dev/session-replay-session-start`) make
each run's first OTLP export reach the receiver, without hurting replay fidelity or time sync?

## Cause

REVL-47768 found that in Wikipedia runs without `SESSION_REPLAY_TRACE=on`, the receiver's first replay record
was walk 7–11, about 8.8 s after device ready, and runs ended with 10 requests instead of 13. With the trace on,
records started at walk 1.

Nothing was lost in transport. `SessionReplayInstrumentation` reads the session with `peekSession()`, so an idle
screen never extends a session, and the recorder drops every frame while no session exists. Only touches called
`getSession()`. Wikipedia's eval app installs replay and session events and nothing else, so no session existed
until the scenario's first tap at about 8 s, after an 8 s `wait` on the welcome screen. The walks ran (their
count is in `st[0]`) but emitted nothing. The trace hid the bug: each walk's `session.replay.trace` record has
no `session.id`, so `SessionLogRecordProcessor` called `getSession()` and started a session at walk 1.

Spans and other logs are not affected: their processors call `getSession()` themselves, and so start the
session. An app whose launch emits any other signal, such as HackerNewsDemo's URLSession spans, records from walk
1 already. The same gap follows a return to the foreground after the session expired.

## Arms

Interleaved by `drive/batch.py`, seed 49415, iPhone 18 Pro Max iOS 27.0 simulators on Revyl, Wikipedia at pin
`18391d6f` with `scenario-wikipedia.json`:
- **before**, 10 runs: `dev/session-replay` `8df1b284`.
- **after**, 10 runs: `9d5ab544`, `8df1b284` plus the fix.
- **trace**, 5 runs: build `3e8ed06f` (`74420358`, `8df1b284` plus the env-gated trace) with
  `SESSION_REPLAY_TRACE=on`, reproducing the trace effect. Not part of the rule.

A run whose receiver gets no request at all is an infrastructure failure: it is excluded and rerun, and reported.

## Metrics

- **Primary, first-export delivery:** a run delivers when its receiver holds a replay snapshot timestamped before
  the scenario's first tap (`run.json` `steps[1].t_epoch_ms`) and the smallest `st[0]` over its replay records
  is 1.
- **Secondary:** replay records received within 10 s of `device_ready_epoch_ms`, by the receiver's `received`
  time, and requests per run.
- **Pixel diff guard:** `score_run.py --screens eval/apps/wikipedia/screens-wikipedia.json`, then
  `motion_score.py --viewer step`; per run and screen label, the median `pixel_diff` of still samples. Screens
  with samples in at least 8 runs per arm, except `welcome`, which the before arm cannot score.
- **Time sync guard:** `|lag.stats_s.p50|` from `summary.json`.

## Decision rule

The fix ships to its dev branch for the Captain if:
- **Primary:** all 10 after runs deliver.
- **Pixel diff:** each guarded screen's effect, after minus before, median of per-run values with a 95 % bootstrap
  CI over runs, has an upper bound of at most +0.5 pp.
- **Time sync:** the `|lag p50|` effect's CI upper bound is at most +100 ms.

## Expected answer

before 0 of 10 deliver, first record at walk 7–11 and about 9 s; after 10 of 10, first record at walk 1 within
3 s of device ready, 12–14 requests per run against 9–11. trace 5 of 5. Guarded screens move by under 0.2 pp
and lag by under 50 ms: after the first tap both arms record the same session the same way.
