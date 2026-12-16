# Thesis: OpenTelemetry Swift instrumentation against Instruments

Preregistered before the first measured run (`measured = 1`). Pilot runs (round 0, `measured = 0`)
were used only to make the harness work: which tables xctrace fills on the simulator, and the
clock alignment. Their numbers are not analysed. The expectations below draw on the code inventory
and on what the pilot showed at n = 1; the measured rounds test whether each holds at n = 10.

## Question

For every event xctrace can observe in an iOS app, which of our instrumentations emit it, and for
those that do, how accurately: detection recall and precision, timing error (p50, p95, bias) and
value error, per signal and per scenario? What does the instrumentation itself cost (all on against
all off)?

Scope: `williazz/opentelemetry-swift` at `dev/fork-main-candidate` 1ebfbc82 plus this harness;
HackerNewsDemo built Release for the simulator; Revyl Mac computers (Apple M5 Pro, virtual; macOS
26.6.2; Xcode and xctrace 27.2); iPhone 18 Pro Max simulator, iOS 27.0. n = 10 runs per scenario
(one round = every scenario once, seeded order). No real device: the claims cover the simulator only.

## Ground truth on the simulator

The pilot settled what xctrace 27.2 records for a simulator app:

| Truth | Source | Note |
| --- | --- | --- |
| Hangs | Hangs / Time Profiler `potential-hangs` (250 ms threshold) | matched injected blocks to < 0.1 ms in the pilot |
| Launch, resume | `com.apple.app_launch_measurement` signposts, recorded with `--all-processes` (begin in SpringBoard, end at the app's first frame) | the App Launch template's `life-cycle-period` table is empty on the simulator |
| Frames, hitches | UIKit `UpdateSequence` and Core Animation `Commit` signposts; a hitch is a gap over 1.5 frame periods | `Hitches`, `Animation Hitches` and `Core Animation FPS` refuse the simulator |
| Main-thread busy, CPU | Time Profiler `time-profile` samples (1 ms) | |
| Signposts | `os_signpost` / `OSSignpostIntervals` | |
| HTTP | the harness's fault server log (server receive/send, bytes, status) | `HTTP Traffic` records 0 rows on the simulator with `--launch`, `--attach` and `--all-processes` |
| Memory | Apple's `footprint` (phys_footprint) sampled every 0.25 s | xctrace exports no Allocations or VM Tracker table |
| Crash | the simulator's `.ips` crash report | xctrace has no crash table |
| Thermal | `Thermal State` | the simulator reports Nominal only |

## Expected answer

**Coverage.** Of the 66 instruments `xctrace list instruments` names, 8 or fewer have a counterpart
we emit in full: hangs, app launch, HTTP requests, signposts (through SignPostIntegration),
crashes, process CPU, memory footprint, and screen first draw. Thread states, syscalls, disk and
file I/O, Swift Concurrency, GCD, leaks and allocations, Core Data, Metal/GPU, os_log, thermal state
and energy are missing. Thermal state, memory warnings and low power are the planned #1350 events
and are missing today.

**Hangs.** For injected main-thread blocks of 260 ms and longer, both tools detect every block:
recall ≥ 0.95 of xctrace's hangs. Blocks of 240 ms and shorter are reported by neither. Matched
hangs agree on start within 5 ms p50 and 20 ms p95, and on duration within 10 ms p50 (bias under
+10 ms, ours longer, because ours ends at the next run-loop observer). Precision ≥ 0.95: false
hangs are rare. Our hang stack names the injected function in ≥ 90 % of injected hangs. Hangs xctrace
sees during launch, before the first activation, are missed by design.

**ANR.** `device.anr` fires on every 6.5 s block, 5.0–5.3 s after the block starts. The recovered
block is also reported as one `device.hang` whose duration is within 20 ms of xctrace's.

**Jitter.** `device.jitter` fires in the 60 %-busy phases (60/100 ms, 12/20 ms) and not in the
30 % phase or the control windows. xctrace's frame signposts show hitches in all three phases, so
recall against hitches is about 2/3 by design: jitter measures main-thread busy rate, not dropped
frames.

**Network.** Every completed request has a span (recall 1.0), with matching status and response
size. Spans start 0.5–5 ms before the server receives the request and end 0.2–5 ms after it sends
the response. The refused connection and the client timeout produce error spans.

**OTLP retries.** Each batch that gets two 503s is sent three times with gaps of 1 s and 1.5 s
(± 20 %); each 429 with `Retry-After: 2` is retried after 2.0–2.4 s; every span is delivered. The
SDK emits no telemetry about its own retries.

**Signposts.** Every span becomes a Points of Interest interval with start and end within 1 ms,
except (a) overlapping spans, whose intervals pair wrongly because SignPostIntegration uses one
signpost ID for every span, and (b) spans with an explicit start time (`app.start`,
`app.screen.time_to_first_draw`), whose interval begins when the span object is created.

**Vitals.** In steady phases, `process.cpu.used_time / window` is within ± 0.15 cores of Time
Profiler's CPU for the same window at p50; readings lag phase changes by up to the 1 s
expiration. `process.memory.usage` is within ± 3 % of `footprint`'s phys_footprint at p50.

**Launch.** `app.start` ends within ± 25 ms of Apple's first-frame signpost at p50 (ours waits
for the second display-link tick, so bias +0 to +17 ms). Ours starts at process start, after
SpringBoard's launch request, so our duration is shorter by 50–300 ms. On the simulator the cold
/ warm type agrees with the harness's reinstall / relaunch in under 80 % of runs, because the
simulator shares the Mac's page cache. Resumes: `app.resume` matches every foreground activation.

**Navigation.** Every scripted push, pop, sheet and switch produces one `app.navigation.complete`.
`app.screen.time_to_first_draw` ends 0–20 ms after the first Core Animation commit following the
navigation.

**Crash.** Every injected crash is reported on the next launch with the `.ips` exception type and
the crashing function in the stack, timestamped within 1 s of the `.ips` capture time. KSCrash also
reports a crash on the launch after xctrace or the harness kills the app (a false positive) in
most runs.

**Overhead.** All on against all off, over the same 15 s tour: app CPU +0.05 to +0.15 s per s
(replay is most of it), main-thread CPU +2 % to +6 %, no added hangs, hitches within ± 2 per run,
footprint +5 to +20 MB. Replay off removes most of the CPU difference.

## Analysis plan

- **Pairs.** `score/score.py` matches each truth event to at most one OTel event (greedy, by
  overlap for intervals, by key for requests, by end time for signposts). Recall = matched truth /
  all truth; precision = matched OTel / all OTel, pooled over runs, with a 95 % Wilson interval.
- **Timing and value errors.** OTel minus truth, in ms (or cores, MB). Per signal and scenario: n,
  p50 with the distribution-free order-statistic 95 % CI, p95 (only from n ≥ 29 pairs), min–max,
  SD, and bias = p50 of the signed error. Pairs are reduced to one value per run first where a run
  contributes many pairs and the claim is about runs.
- **Overhead.** Difference of medians (on − off, noreplay − off) with a 95 % percentile bootstrap
  (10,000 resamples per arm, seed 1353).
- **Failures.** A run fails if xctrace produced no sync signposts or no OTLP data reached the
  collector (on arms). Failed runs stay in `runs.csv`; statistics use successful runs, and the
  failure section repeats each affected cell with failures counted against us.
- **Never** a mean as the summary, t-tests, p-values, outlier removal or best-of-n.

## Decision rule for the gap list

A signal is **emitted** when it has a counterpart and its p50 timing error is within one frame
(16.7 ms) and recall ≥ 0.9; **partial** when it exists but misses either bar, or the value is not
comparable; **missing** when we emit nothing for what xctrace sees. Gaps are ranked by user impact:
missing user-visible failures (crashes, hangs, hitches) first, then wrong values on emitted
signals, then false positives, then missing diagnostics.
