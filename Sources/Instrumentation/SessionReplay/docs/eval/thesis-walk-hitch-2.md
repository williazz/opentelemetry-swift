# Thesis: SwiftUI text read outside walks

Written 2026-12-07 before the first measured run of this study, and committed with the change it
tests. It follows [thesis-walk-hitch.md](thesis-walk-hitch.md), which stays unchanged. Nothing here
changes after the first measured run.

Probe runs shaped the expectations below and are excluded from every result: `wkdef1`–`wkdef5`,
`hndef1`–`hndef5` and the profiler run `wkprof5`, all marked `"measured": 0`. Only `wkdef4`,
`wkdef5`, `hndef4` and `hndef5` ran the change as committed.

## Cause

Round 1 capped SwiftUI text reads at 6 ms per walk. That removed the 100 ms walks, but every
Wikipedia run still walked for 29–34 ms. A profiler build of the round-1 code (`wkprof4`) and of
an intermediate fix (`wkprof5`) located the remainder in single reflection calls that no budget
can split:
- the first reflection of a hosting view type, 10–16 ms to find its view updater;
- reading the updater's `lastTime`, 3–9 ms on the first read after a render;
- a display-list item of a content type not seen before, 4–17 ms.

Warming each new host type in deferred turns, the intermediate fix, still left 17–24 ms walks.
Warmed hosts paid `lastTime` and new item types inside the walk.

## Change

[`8c127d74`](https://github.com/williazz/opentelemetry-swift/commit/8c127d742fe012c1e2b5e77358739bd5d97f0c83)
on `dev/session-replay-walk-defer` takes all SwiftUI reflection out of the walk.
- **In the walk:** a walk returns the runs last read for each hosting view and queues the view.
- **In the reader:** a reader runs in later main-queue turns, 20 ms after it is scheduled. Each turn takes reflection steps until about 4 ms have passed. A step is finding the updater, reading `lastTime`, opening the list, or reading items. A step not yet seen to finish under 1 ms, such as a type's first reflection, only ever starts a turn.
- **Bringing text forward:** when a read changes what a host shows, the reader brings the next walk forward, no sooner than the minimum interval after the last walk.
- **Accounting:** records carry a fourth `st` counter, the longest deferred turn since the previous record. Deferred time counts in the main-thread total.

[`dcf9d3a9`](https://github.com/williazz/opentelemetry-swift/commit/dcf9d3a938c633d039f538dc9fbe37ab6a4e28b1)
adds `deferred_ms_max`, `turn_ms_max` and `slow_turn_records` to `gap_cost.py`.

## Question

Does `8c127d74` keep every main-thread turn replay runs, walks and deferred turns alike, within
one 60 Hz frame (16.7 ms) on Wikipedia and HackerNewsDemo, without lowering fidelity?

## Arms

| Arm | SDK | Wikipedia build | HackerNewsDemo build |
| --- | --- | --- | --- |
| `before` | `a4f9daab` (round 1's fix, as on `dev/session-replay`) | `14008d95` | `9223b751` |
| `after` | `8c127d74` | `cbff375d` | `27b261e2` |

Ten runs per arm and app, arms interleaved by `drive/batch.py` with seed 47144 for Wikipedia and
47145 for HackerNewsDemo, two workers each. The run ids are `wkr*` and `hnr*`. Scenarios and settings
are as in round 1: `wikipedia-v1` and `tour-v1`, replay on with defaults, touches recorded, text
and images unmasked.

## Metrics

- **Primary, hitch:** per run, the longest main-thread turn (`turn_ms_max`), the larger of the
  longest walk and the longest deferred turn. Also the records whose interval held a turn over
  16.7 ms (`slow_turn_records`). The `before` SDK runs no deferred turns, so its turn is its walk.
  `walk_ms_max` and `deferred_ms_max` are reported beside them.
- **Primary, fidelity:** pixel diff, the share of differing pixels in motion and still windows,
  under the step viewer (`motion_score.py`).
- **Secondary fidelity:** V1 pixel diff, text recall, screen agreement, and step and V1 edge SSIM.
- **Cost:** main-thread ms per walk and share, both now including deferred turns.

Per arm: p50 with the order-statistic 95 % CI. The effect is `after` minus `before`, the
difference of medians with a 95 % bootstrap CI (10,000 resamples, seed 47800). Pixel effects come
from their own stream with the same seed, via `gap_report.py --compare after-before`. No means and
no outlier removal. A failed run is retried once under a new id.

## Decision rule

The bar is that no main-thread turn exceeds 16.7 ms: `turn_ms_max` at most 16.7 ms in every `after`
run on both apps.

Merge `8c127d74` into `dev/session-replay` if all three hold:
- **Hitch:** on both apps, the `turn_ms_max` effect has a CI wholly below 0.
- **Primary fidelity:** on both apps, the pixel diff effect's CI upper bound is at most +1.0 pp, in motion and in still windows.
- **Secondary fidelity:** the text recall, screen agreement and step edge SSIM effects have CI lower bounds of at least −0.02.

## Expected answer

1. **Turns shrink on both apps.**
   - Wikipedia: `turn_ms_max` falls from a p50 of about 32 ms to about 20 ms, and `walk_ms_max` to about 18 ms.
   - HackerNewsDemo: from about 19 ms to about 12 ms.
   - Both CIs are wholly below 0.
2. **HackerNewsDemo meets the bar; Wikipedia does not.**
   - HackerNewsDemo: at least 8 of 10 `after` runs keep every turn at or under 16.7 ms.
   - Wikipedia: at least 8 of 10 `after` runs have one to two turns over it, all at the onboarding steps (welcome to privacy).
     - The walks are about 18 ms: the UIKit walk during the onboarding transition, with no reflection.
     - The deferred turns are 17–25 ms: the process's first SwiftUI reflection.
   - No `after` turn on either app exceeds 30 ms.
3. **Cost rises slightly on Wikipedia.** Main-thread ms per walk, now including deferred turns, rises 0.1–0.6 ms there, because walks also run when a read changes text. HackerNewsDemo stays within ±0.3 ms.
4. **Fidelity holds.** Text now arrives one reader turn and up to one minimum walk interval later. Pixel diff in motion and still moves by under 1 pp on both apps, and every secondary CI lower bound stays above −0.02.
