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

## Result

25 runs, ssr01–ssr25, none excluded. Builds: before `d8fae557`, after `5bcca1bd`, trace `3e8ed06f`.

| arm | delivers | first record walk | first record after device ready | first request | records in first 10 s | requests |
|---|---|---|---|---|---|---|
| before | 0 / 10 | 7–14 | 8.6–8.9 s | 11.5 s (median) | 0 | 7–10 |
| after | 10 / 10 | 1 in all | 1.4–4.2 s | 6.1 s | 7 | 10–11 |
| trace | 5 / 5 | 1 in all | 2.6–3.9 s | 6.3 s | 14 | 13 |

In the before arm, the receiver held no record of any kind before the first tap, `session.start` included. In
the after arm, `session.start` and the first snapshot arrive in the first export.

| guard | after | before | effect [95 % CI] | limit | |
|---|---|---|---|---|---|
| pixel diff, article | 26.28 % | 26.28 % | +0.00 pp [+0.00, +0.01] | +0.5 | pass |
| pixel diff, explore | 18.28 % | 18.28 % | +0.00 pp [−0.01, +1.40] | +0.5 | **fail** |
| pixel diff, languages | 5.05 % | 5.05 % | +0.00 pp [+0.00, +0.00] | +0.5 | pass |
| pixel diff, privacy | 7.43 % | 7.42 % | +0.01 pp [−0.03, +0.35] | +0.5 | pass |
| pixel diff, results | 22.95 % | 22.93 % | +0.03 pp [−0.10, +0.07] | +0.5 | pass |
| pixel diff, search | 2.07 % | 2.07 % | +0.00 pp [−0.01, +0.01] | +0.5 | pass |
| pixel diff, topics | 4.11 % | 4.11 % | +0.00 pp [−0.01, +0.01] | +0.5 | pass |
| \|lag p50\| | 57 ms | 68 ms | −11 ms [−86, +65] | +100 | pass |

The primary and the lag guard pass. The explore guard fails its CI bound with a zero median effect. Explore's
still frames sit in two modes, about 5 % before the feed loads and 18.3 % after, so per-run medians take two
values (16.9 % and 18.3 %, and 5.8 % for ssr09, a before run that spent most of its explore time in the first
mode). The after arm's worst run, 16.88 %, matches the before arm's 16.86 %. Any resample with more low runs in
one arm moves the median by 1.4 pp, so this guard cannot pass at n = 10 even when nothing changed. Dropping ssr09
still gives [−0.01, +1.39]. By the rule as written, the change does not ship; the case to waive the guard rests
on the identical medians and on the fix's reach: a session that exists from launch changes nothing after the
first tap.
