# Thesis: the walk hitch on large SwiftUI screens

Written 2026-12-06 before the first measured run of this study, and committed with the harness it
uses. It adds to [thesis.md](thesis.md), [thesis-swiftui-text.md](thesis-swiftui-text.md) and
[thesis-gap.md](thesis-gap.md), which stay unchanged. Nothing here changes after the first measured
run.

Probe runs shaped the expectations below and are excluded from every result: `wkprof1`–`wkprof4`,
`hnprof1`–`hnprof4` (profiler builds) and `wkwpb1`, `wkwpa1`, `hnwpb1`, `hnwpa1` (the two arms),
all marked `"measured": 0`.

## Cause

A diagnostic build (`dev/session-replay-walk-profile`) timed each subtree of every walk over 12 ms.
On Wikipedia's search tab one walk took 107 ms, 80 ms of it in `SwiftUIDisplayList.textRuns` on a
single `_UIHostingView<WMFHistoryView>` with 19 views under it. Splitting that read showed where
the time goes: finding the attributed string in each text item took 20–30 ms per item. The search
walked the text content view depth first by `Mirror`, entering every field to depth 3, layout
caches and their arrays included, before it reached `text.storage`. The UIKit walk itself stayed
under 10 ms. Smaller costs remain on the first read of each new SwiftUI host type: 10–16 ms to
find the view updater and 3–9 ms to read its `lastTime`, which are runtime reflection metadata
resolved once per type.

## Change

Two commits on `dev/session-replay`:

1. [`02820ff0`](https://github.com/williazz/opentelemetry-swift/commit/02820ff0a88f9194d7a4119e06726d05f08beaae)
   adds a third `st` counter, the longest single walk since the previous record, so the harness
   measures single walks rather than a bound.
2. [`a4f9daab`](https://github.com/williazz/opentelemetry-swift/commit/a4f9daab7eb3975ba885bacaf8cdf652855a7f6a)
   reads text by the path learned once per content type (`text.storage`, `text.string`, else a
   breadth-first search that skips collections), and gives SwiftUI text reads 6 ms per walk. A read
   that runs out keeps its place and resumes on the next walk; until it finishes, the host's
   previous runs, or the runs read so far, stand in.

## Question

Does `a4f9daab` keep every walk within one 60 Hz frame (16.7 ms) on Wikipedia and HackerNewsDemo,
without lowering fidelity?

## Arms

| Arm | SDK | Wikipedia build | HackerNewsDemo build |
| --- | --- | --- | --- |
| `before` | `02820ff0` | `49484088` | `6fae6aa3` |
| `after` | `a4f9daab` | `14008d95` | `9223b751` |

Both arms carry the `st` counter, so the comparison is like for like. Wikipedia is the pin and
scenario `wikipedia-v1` from the gap study, and HackerNewsDemo the `tour-v1` scenario. Ten runs per
arm and app, arms interleaved by `drive/batch.py` (seed 47142 Wikipedia, 47143 HackerNewsDemo,
two workers), run ids `wkh*` and `hnh*`. Replay is on with its defaults, touches recorded, text and
images unmasked, as in earlier studies.

## Metrics

- **Hitch:** per run, the longest walk (`walk_ms_max`) and the number of records whose interval
  held a walk over 16.7 ms (`slow_walk_records`), from `gap_cost.py`.
- **Cost:** walk p99 bound, main-thread ms per walk and share (`score_run.py`, `gap_cost.py`).
- **Fidelity:** text recall, screen agreement, edge SSIM (`score_run.py`), and motion and still
  edge SSIM for the step and V1 viewers (`motion_score.py`).

Per arm: p50 with the order-statistic 95 % CI. The effect is `after` minus `before`, the difference
of medians with a 95 % bootstrap CI (10 000 resamples, seed 47800), from `gap_report.py --compare
after-before`. No means, no outlier removal. A failed run is retried once under a new id.

## Decision rule

The bar is that no walk exceeds 16.7 ms: `walk_ms_max` at most 16.7 ms in every `after` run on
both apps. Ship `a4f9daab` if, on Wikipedia, the `walk_ms_max` effect has a CI wholly below 0, and
fidelity holds on both apps: the effect's CI lower bound is at least −0.02 for text recall, screen
agreement, and still and motion edge SSIM.

## Expected answer

1. **The text-read hitch is gone.** On Wikipedia, `walk_ms_max` falls from a p50 of about 95 ms to
   about 30 ms, with a CI wholly below 0. No `after` run on either app has a walk over 50 ms.
2. **The 16.7 ms bar fails.** Most `after` runs on both apps still hold one to five walks between
   17 and 35 ms. They are first reads of a new SwiftUI host type (updater lookup and `lastTime`,
   which the 6 ms cap can't split because each is one reflection call) and the first walks after
   launch, whose UIKit walk is cold.
3. **HackerNewsDemo changes little.** Its `before` p50 `walk_ms_max` is about 30 ms; `after` is
   within ±10 ms of it, with a CI that includes 0.
4. **Cost falls on Wikipedia.** Main-thread ms per walk drops from about 6 to about 4, and the walk
   p99 bound from about 90 to about 30 ms. HackerNewsDemo is unchanged within ±0.3 ms per walk.
5. **Fidelity holds.** Text recall p50 is 0.93 on Wikipedia and 1.0 on HackerNewsDemo in both arms.
   Every fidelity effect's CI lower bound is above −0.02. Text deferred by the cap appears one walk
   later, which edge SSIM at 30 fps barely sees.
