# Thesis: deferred SwiftUI reads with the walk-stall fix

Written 2026-12-07 before the first measured run of this study, and committed with the change it
tests. It follows [thesis-walk-hitch-2.md](thesis-walk-hitch-2.md), whose study failed its rule
on tail runs. Nothing here changes after the first measured run.

Probe runs shaped the expectations below and are excluded from every result: `hnst01`–`hnst06`,
`wkst01`–`wkst06`, `wkcp01`–`wkcp08`, `hnfx01`–`hnfx08` and `wkfx01`–`wkfx08`, all marked
`"measured": 0`. The `fx` probes ran the change below plus a diagnostic probe
(`dev/session-replay-walk-stall-fix-probe`); the others ran round 2's code plus the probe.

## Cause

Round 2's failures came from runs where replay stopped walking for 2.1–5.6 s, longer than the
scheduler's 2 s longest interval, and from single 47–56 ms turns. A probe that logged every
scheduler decision and the lateness of the main and capture queues found four causes of gaps:
- **The budget after a slow walk.** The next walk waited until the walk's cost fit the 2 %
  budget, 50 times its duration: 42–63 ms walks became 2.1–3.1 s gaps, and touches could not cut
  them short. Every stall in round 2's `before` arm follows a 33–58 ms walk.
- **The capture queue.** The next walk was scheduled only after the utility-priority capture queue
  had recorded the previous one. On Wikipedia that queue started work up to 2.2 s late, one gap
  reached 3.35 s, and the reader's requests for an early walk were dropped meanwhile, because they
  compared against the stale schedule.
- **Idle backoff.** With change-driven walks off by default, a walk that finds nothing new backs off
  towards 2 s, and the timer fires up to 10 % late. This is the design, and only gaps after an
  unchanged walk show it.
- **The app's own main thread.** Typing on HackerNewsDemo and Wikipedia blocks the app's main thread
  for 0.45–1.4 s.

wkr03's 56 ms walk ran no reflection. Eight probes timing walks by thread CPU found no walk over
24.2 ms, and that one spent 96 % of its time on the CPU. Its cause is not established.

## Change

[`03181336`](https://github.com/williazz/opentelemetry-swift/commit/03181336c0ef8b3d6e2698ee757a70e8b4f2a0a3)
on `dev/session-replay-walk-stall-fix`, on top of round 2's deferred reads (`8c127d74`):
- **Scheduling on the main thread:** each walk schedules the next as it ends. The capture queue's
  result then only sets the interval, a change resetting it and no change backing it off, and moves
  the next walk unless a touch or a change has moved it since. A walk waits only while two
  captures are pending, and the first to finish resumes it.
- **A budget bucket:** the 2 % budget fills a bucket of up to 100 ms of main-thread time, and each
  walk drains its duration. One slow walk spends saved time instead of stopping replay. Walks that
  outrun the bucket stretch the interval as before.

The commit after it adds `walk_gap_ms_max` and `stall_gaps` to `gap_cost.py`: the longest time
between two consecutive walks, and the number of those gaps over 2.25 s.

## Question

Do round 2's deferred reads plus `03181336` keep every main-thread turn replay runs within one
60 Hz frame (16.7 ms) on Wikipedia and HackerNewsDemo, stop walk stalls, and keep fidelity?

## Arms

| Arm | SDK | Wikipedia build | HackerNewsDemo build |
| --- | --- | --- | --- |
| `before` | `a4f9daab` (round 1, as on `dev/session-replay`) | `14008d95` | `9223b751` |
| `after` | `03181336` | `43575701` | `6ef790a3` |

Twenty runs per arm and app, arms interleaved by `drive/batch.py` with seed 47146 for Wikipedia and
47147 for HackerNewsDemo, three workers, Wikipedia first and HackerNewsDemo after it. The run ids are `wkt*` and
`hnt*`. Scenarios and settings are as in rounds 1 and 2: `wikipedia-v1` and `tour-v1`, replay on
with defaults, touches recorded, text and images unmasked.

## Metrics

As in round 2, plus the stall metrics:
- **Primary, hitch:** `turn_ms_max`, the longest main-thread turn per run, walk or deferred read,
  and `slow_turn_records`.
- **Primary, fidelity:** pixel diff in motion and still windows under the step viewer.
- **Stalls:** `stall_gaps` and `walk_gap_ms_max`.
- **Secondary fidelity:** V1 pixel diff, text recall, screen agreement, and step and V1 edge SSIM.
- **Cost:** main-thread ms per walk and share, both including deferred reads.

Per arm: p50 with the order-statistic 95 % CI. The effect is `after` minus `before`, the
difference of medians with a 95 % bootstrap CI (10,000 resamples, seed 47800), via
`gap_report.py --compare after-before`. No means and no outlier removal. A failed run is retried
once under a new id.

## Decision rule

The same rule as round 2. Merge `03181336` and round 2's commits into `dev/session-replay` if all
three hold:
- **Hitch:** on both apps, the `turn_ms_max` effect has a CI wholly below 0.
- **Primary fidelity:** on both apps, the step pixel diff effect's CI upper bound is at most
  +1.0 pp, in motion and in still windows.
- **Secondary fidelity:** the text recall, screen agreement and step edge SSIM effects have CI
  lower bounds of at least −0.02.

The bar is that every `after` run has `turn_ms_max` at most 16.7 ms. The stall metrics are reported
beside the rule and don't decide it.

## Expected answer

1. **Turns shrink on both apps, with CIs wholly below 0.** Wikipedia `turn_ms_max` falls from a p50
   of about 32 ms to about 20 ms, and HackerNewsDemo from about 16 ms to about 10 ms.
2. **Stalls stop.** At least 19 of 20 `after` runs per app have no stall gap. In the `before` arm,
   2–5 of 20 runs per app have one or more, each after a walk of over 30 ms.
3. **The bar holds on HackerNewsDemo and fails on Wikipedia.** At least 15 of 20 HackerNewsDemo
   `after` runs keep every turn at or under 16.7 ms. At most 3 of 20 Wikipedia `after` runs do; the
   rest have 17–31 ms turns at the welcome screen's first walk and at first reflections later.
4. **Fidelity holds.** Both step pixel diff effects stay within ±1 pp with CI upper bounds at most
   +1.0 pp on both apps, and every secondary CI lower bound stays at or above −0.02.
5. **Cost holds per walk and rises in share.** Main-thread ms per walk moves by under 0.6 ms on both
   apps. Wikipedia's main-thread share rises 0.1–0.4 pp, because text changes and the bucket allow
   more walks.
