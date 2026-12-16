# Thesis: `OSLogInstrumentation` against the `os_log` instrument

Written before the first measured run. Scored by `score/oslog.py` (fidelity) and `score/score.py` plus
`score/analyze.py` (overhead). Every gated rule must hold on each of the two iPhone 17s, or the branch fails.

## Signal

`OSLogInstrumentation` (dev/instruments-os-log) reads the process's own entries from
`OSLogStore(scope: .currentProcessIdentifier)` every 10 s and when the app leaves the foreground. It exports
error and fault entries as log records under the scope `io.opentelemetry.oslog`:

| Field | Value |
| --- | --- |
| time | the entry's date |
| severity | error 17 (`ERROR`), fault 19 (`ERROR3`) |
| body | the message rebuilt from the format string; strings, objects and data not marked public are `<private>` |
| `ios.log.subsystem`, `ios.log.category`, `ios.log.sender`, `thread.id` | from the entry |
| `ios.log.dropped` | entries the rate limit dropped since the previous record |

Rate limit: 40 records, then one every 4 s; one subsystem gets at most 20 of the burst. No OTel semantic convention
covers unified logging, so the attributes use the `ios.log.*` namespace.

## Arms

- **on**: dev/instruments-os-log-eval, Release, `OSLogInstrumentation` installed (the default).
- **off**: the same build launched with `EVAL_OSLOG=off` (`-INSTRUMENTS_EVAL_OSLOG off`), which skips `install()`.

## Truth

The `os_log` instrument's `os-log` table: every row of the app process whose message type is Error or Fault. Its
time is put on the wall clock with the `sync` signposts, as every other scorer does.

## Scenario `oslog` (42 s recording)

After three `sync` signposts the app logs 24 entries under `io.opentelemetry.instruments-eval.log`, one every 0.5 s,
at levels drawn from debug, info, default, error and fault by the run's seed. Each carries a public sequence number
and a private canary string (`secret=CANARY-<n>`). After 2 s it logs 40 errors in 0.5 s, then waits 13 s for the next
read. Apple's frameworks log their own errors in the same process; they are truth too.

A row pairs with the record of the same subsystem and category whose time is nearest, within 50 ms.

## Rules (per phone, n = 5 runs of `oslog` with `on`)

1. **Recall.** Pooled, at least 98 % of the steady-phase error and fault rows of the eval subsystem have a record,
   and at least 90 % in every run.
2. **Nothing lost silently.** In every run, records paired with a row plus the sum of `ios.log.dropped` equal the
   error and fault rows up to the last record's time, exactly.
3. **Precision.** No record without a row, no record of the eval subsystem below error, no row paired twice.
4. **Time.** |record time − row time| p95 ≤ 10 ms and max ≤ 20 ms, pooled. (Simulator pilots: records run
   1.3–5.0 ms early, p95 3.8 ms; the sync alignment alone spreads up to 3.3 ms.)
5. **Severity.** Error rows carry 17 and fault rows 19 in 100 % of pairs.
6. **Body.** Every paired eval-subsystem record equals the row's message with the private argument's value removed.
7. **Privacy.** No record contains `CANARY`, and every paired steady-phase record reads `secret=<private>`.

Reported, not gated: delay from entry to export (expected ≤ 12 s, the read interval plus its leeway), record JSON
bytes per minute (simulator pilots: about 55 KB/min in this scenario, which logs 64 entries in 15 s on purpose).

## Overhead (per phone, `tour-noreplay`, n = 5 with `on` and 5 with `off`, interleaved)

8. Added app CPU (median `cpu_per_s`, on − off) ≤ 0.01 cores; CPU in `OSLog` frames p50 ≤ 0.005 s per run.
9. Added main-thread share ≤ 0.2 percentage points (the bridge never runs on the main thread).
10. Footprint p50, on − off, ≤ +2 MB.
11. No added hangs or hitches: median hangs and missed frames with `on` not above `off`.
12. Payload: added OTLP bytes on the wire (the fault server's `otlp` request bytes, on − off, medians) ≤ 20 KB per
    minute of tour. The tour starts at launch, so this includes the launch burst and overstates the steady state.

Reported, not gated: `logd` CPU from Activity Monitor, where `OSLogStore` does its work (Mac probe: about 20–30 ms
of `logd` CPU per read, so about 0.003 cores at one read per 10 s).

## Expected

Rules 1–12 hold. On the simulator (n = 2 pilots, unscored for the gate), rules 1–7 held after two fixes found there: launch-time CoreTelephony
errors used up a 20-record burst (now 40, with a per-subsystem cap), and the simulator's store returned private
values unredacted (the body is now rebuilt from the format string). The device may redact before the bridge sees the
entry; rule 7 holds either way. A one-run simulator tour pair added 2.6 KB of OTLP (about 11 KB/min, launch
burst included) and 0.004 s of CPU in `OSLog` frames.

## Amendment 1 (after device row 2, 2026-12-16)

Scoring only; no rule or bar changes. xctrace 16.0 pads each interpolated argument in the `os-log` message column
with spaces (`seq= 0  phase=steady secret= CANARY-0`); Apple's own rows show the same padding. Rule 6 now compares
against the row message with `= +` collapsed to `=` and runs of spaces to one (`unpadded` in `score/oslog.py`).
The device run failed rule 8b (OSLog frames 0.006 s p50 per tour against 0.005 s); that verdict stands.
