# Thesis v2: `OSLogInstrumentation` against the `os_log` instrument

**Written after device rows 2 and 13, which failed [v1](oslog-thesis.md), and before any v2 run.** The bars below
were set from the Captain's conditions of 2026-12-16 15:05Z, not from new data. Scored by `score/oslog.py` (signal)
and `score/score.py` plus `score/analyze.py` (overhead). Gate: Anam's iPhone 17, n = 10.

## What changed from v1, and why

- **Rule 4 is split.** In row 13, `OSLogEntry.date` (the unified log's clock) disagreed with `Date()` by a constant
  41–79 ms per run, drifting about 1.5 ms/min. In row 2 they agreed within 4 ms. Records passed the entry date through
  exactly: with each run's offset removed, every signal rule held with residuals ≤ 1 µs. The v1 pairing window
  then mis-paired or missed rows, so rules 1–3 and 6 failed with it. v2 measures the skew in the app and pairs on the
  log's clock. The wall-clock check stays, gated wherever the skew can't explain a failure.
- **Rule 8b is per minute over a longer tour.** v1 barred OSLog-frame CPU at 5 ms per 14.3 s tour, which sits at
  Time Profiler's 1 ms resolution: per-run values were 3–6. v2 keeps the same tightness, 5 ms / 14.3 s ≈ 21 ms/min,
  rounded down to 20 ms/min, over three tours back to back, about 43 s.
- **n = 10, one phone.**

## Signal

Unchanged from v1 at dev/instruments-os-log@8fd2ec3c, with one exception: the bridge reads every 10 s and on
`didEnterBackground`, no longer on `willResignActive`. Each record's `timestamp` is the entry's `OSLogEntry.date`
and its `observed_timestamp` is the read's `Date()`, so a consumer can see the log clock's skew.

## Arms

- **on**: dev/instruments-os-log-eval at this thesis's commit, Release, `OSLogInstrumentation` installed (default).
- **off**: the same build with `EVAL_OSLOG=off`, for overhead only.

## Truth

The `os_log` instrument's `os-log` table, as in v1: every Error or Fault row of the app process, its time put on
the wall clock with the `sync` signposts.

**Log-clock skew.** At the start and the end of `oslog`, the app logs one notice (below the bridge's level, so
it is neither truth nor exported) between two `Date()` reads. It reads that entry back from `OSLogStore` and marks
`oslog clock probe=<n> skew_us=<entry date − midpoint>`. A run's skew is the mean of its probes.

## Scenario `oslog` (42 s recording)

As in v1, plus the two probes. A row pairs with the record of the same subsystem and category nearest on the log's
clock (record time − skew), within 50 ms. A run without a probe mark is re-run, like a run without `sync`.

## Rules (n = 10 runs of `oslog` with `on`)

1. **Recall.** Pooled, ≥ 98 % of steady-phase eval error and fault rows have a record, and ≥ 90 % in every run.
2. **Nothing lost silently.** In every run, paired records + Σ `ios.log.dropped` = error and fault rows up to the
   last record's time, exactly.
3. **Precision.** No record without a row, no eval record below error, no row paired twice.
4. **Time.**
   - **4a, wall clock.** |record time − row time| p95 ≤ 10 ms and max ≤ 20 ms, pooled over the runs whose
     |skew| ≤ 5 ms. A run with |skew| > 5 ms is reported with its skew and not gated. If no run qualifies, 4a is
     reported only.
   - **4b, log clock.** |record time − skew − row time| p95 ≤ 10 ms and max ≤ 20 ms, pooled over every run.
5. **Severity.** Error → 17, fault → 19 in 100 % of pairs.
6. **Body.** Every paired eval record equals the row's message (xctrace 16's argument padding removed) with the
   private value removed.
7. **Privacy.** No record contains `CANARY`; every paired steady record reads `secret=<private>`.

Reported, not gated: each run's skew and its drift between probes, entry-to-export latency, record JSON bytes per minute.

## Overhead (`tour-steady-noreplay`, 60 s recording: three tours back to back, about 43 s; n = 10 on, 10 off, interleaved)

Windows for this scenario don't depend on early signposts. In simulator pilots:
- A 105 s recording lost its first 30 s of signposts in both arms. The deferred recording's buffer holds about 70 s of
  the tour's UIKit and Core Animation signposts.
- At 60 s, the `on` arm alone lost its first 15 s, up to just after the bridge's first log-store read, while
  `off` kept them. Two other `on` runs hung xctrace at stop.

So:
- **CPU and footprint window:** from the app's first Time Profiler sample (launch) to the `done` mark, in both arms.
  Clock alignment uses the closing `sync` signposts.
- **Hangs and missed frames (rule 11):** counted over the last 30 s before `done`, in both arms.
- **Re-runs:** a run without its closing `sync` or `done` is re-run. Hung xctrace runs and lost opening signposts are
  counted and reported per arm.

8. **CPU.**
   - **8a.** Added app CPU (median `cpu_per_s`, on − off) ≤ 0.01 cores.
   - **8b.** CPU in `OSLog` frames (`sdk_cpu_ms_per_min:OSLog`, the `signals.py` pattern divided by the window above),
     p50 of `on` runs ≤ 20 ms per minute.
9. Added main-thread share ≤ 0.2 percentage points.
10. Footprint p50, on − off, ≤ +2 MB.
11. Median hangs and missed frames with `on` not above `off`.
12. Added OTLP bytes on the wire (medians, on − off) ≤ 20 KB per minute of tour.

## No disturbance to Instruments (added before any v2 run, at the Captain's direction)

The plan allows no behaviour change to the host. A developer's own Instruments recording is part of the host.
Simulator pilots of `tour-steady-noreplay` at 8fd2ec3c (n = 3 `on`, 2 `off`):
- `on`: 3 of 3 runs disturbed. Two hung xctrace at stop. One lost every signpost from before the bridge's first read,
  opening `sync` included.
- `off`: 0 of 2 disturbed.

13. **Disturbance.** Over every attempt of `tour-steady-noreplay`, re-runs included, the runs the app disturbed with
    `on` are no more than with `off`. A run is disturbed when xctrace was killed, or fewer than its five `sync`
    signposts reached the trace. `score/disturbance.py --on … --off …` prints `rule_13`; keep each first attempt
    as `<run>.attempt1` before re-running. Reported: signposts per second in the first 10 s after launch over the
    last 30 s, p50 per arm.

If rule 13 fails, os-log does not ship as is. It ships only with a mitigation that keeps the signal and passes rule
13 the same way, or it goes in the matrix as n/a-in-prod.

## Expected

- **Signal:** rules 1–7 hold.
- **Rule 4b:** residuals are well under 1 ms. Row 13's residuals were ≤ 1 µs once the offset was removed.
- **Rule 8b:** the first read costs 2–5 ms and each later read 1–3 ms (row 2's profile). About 4–5 reads in a window of
  about 45 s gives roughly 10–20 ms/min, so 8b may fail. If it does, the branch fails.
