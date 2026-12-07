# Thesis: connectivity on every signal and `network.change`

Written before the first measured `netflap` or `netcost` run of the after build. Scored by
`score/network.py`; every rule below holds at n = 10 runs per arm, or the fix fails.

## Arms

- **before**: `dev/instruments-eval` plus the eval commit, built without `NETWORK_CONNECTIVITY`. The SDK is the
  fork candidate's, without `dev/network-connectivity`.
- **after**: the same plus `dev/network-connectivity`, built with `NETWORK_CONNECTIVITY`, which registers
  `NetworkConnectivitySpanProcessor`, `NetworkConnectivityLogRecordProcessor` and `NetworkChangeInstrumentation` with
  their defaults (burst 5, one more every 10 s).

Both run on one booted iPhone 18 Pro Max simulator, interleaved in a seeded order (seed 48944).

## Truth

The host's own `NWPathMonitor` (`mac/pathwatch.swift`, `path.jsonl`). The simulator shares the host's network, so
the host losing its primary IPv4 service (`mac/netstate.swift` removes its state from configd and restores it) is the
connection loss the app sees; `localhost`, which carries the OTLP exports and the scenario's requests, keeps working.
A satisfied path over Ethernet is `wired`, an unsatisfied one `unavailable`.

`netflap` drives, in seconds from the start of the recording: network down at 18, up at 21, down at 24, up at 25,
24 toggles every 250 ms from 28 (a flap), down at 44, up at 46. The app emits a span and a log record every 100 ms and a
request every second for 40 s.

## Rules

Bug 1, connectivity is missing from spans, logs and events, and wrong on HTTP spans:

1. After: at least 99 % of `eval.tick` spans, `eval.net` log records and HTTP spans carry `network.connection.type`,
   in every run.
2. After: at least 99 % of those not within 300 ms of a path change carry the truth's type at their timestamp,
   pooled over runs.
3. Before: no `eval.tick` span or `eval.net` record carries it (the bug reproduces).

Bug 2, no `network.change` event:

4. After: every path change outside the flap (6 per run) has an event with the new type whose timestamp is within
   250 ms of the truth's: recall 60/60.
5. After: at least 99 % of events match a path change of the same type within 250 ms (precision), and every event's
   `network.connection.previous.type` is the type of the event before it (the first: the truth before it).
6. After: no run has more than 5 + its recording length / 10 s events (11 for a 60 s recording); the last event of
   every run has the final truth type.
7. Before: no `network.change` event.

Cost (`netcost`, 20 alternating blocks of 2,000 signals per run, thread CPU time):

8. After: the p50 over runs of each run's median added CPU is at most 2 µs per span and 2 µs per log record.

## Expected

Rules 1–8 hold. Detection error p50 under 50 ms; the change after the flap budget is spent (up at 46 s) is reported
late, with an emission delay of about 2 s, and its timestamp still within 250 ms. Added CPU about 0.5 µs per signal
with one attribute.

## Amendment, before any measured run

The first pilot (n = 1, unscored) took the host's default route away instead. The host's `NWPathMonitor` saw every
change, the simulated app's saw none, and the app started its scenario 11.7 s into the recording, before the first
change was due. The harness now removes the primary IPv4 service's state from configd, which a host check showed
reaching `NWPathMonitor` within 150 ms, and every drive time moved 6 s later in a 60 s recording. The rules are
unchanged.
