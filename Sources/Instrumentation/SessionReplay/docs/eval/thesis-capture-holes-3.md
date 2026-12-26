# Thesis: no capture hole over 1 s, round 3

Written 2026-12-07 before the first measured run of this round, and committed with the change it
tests. It follows [thesis-capture-holes-2.md](thesis-capture-holes-2.md), whose round failed its
rule. Nothing here changes after the first measured run.

Probe runs shaped the expectations below and are excluded from every result: rounds 1 and 2's
probes and measured runs (`hhp*`, `hwp*`, `hdp*`, `hha*`, `hwa*`, `hda*`, `hhb*`, `hwb*`, `hdb*`,
`hnh*`, `wkh*`, `wdh*`, `hnq*`, `wkq*`, `wdq*`), and `hhc01`, `hwc01` and `hdc01` on this
round's `after` builds, all marked `"measured": 0` or kept out of the report's roots.

## Rounds 1 and 2

Round 1 failed on one Wonderous run (see [thesis-capture-holes-2.md](thesis-capture-holes-2.md)).
Round 2 let four captures queue before a walk waited. Its `after` arm had no SDK hole in 58 of 60
runs, against holes in all 60 `before` runs (806 in all). `hnq19` had six, up to 3.2 s, and
`wdq21` four, up to 1.35 s: the capture queue fell 2–5.5 s behind and four captures filled.
Capture-queue blocks also ran longer in the `after` arm (HackerNewsDemo p99 54 ms against 17 ms,
max 3.8 s against 76 ms), so walking while captures run adds to the backlog. That failed the
rule.

## Cause

Recordings show gaps of 2–16 s with no new record while the app's screen moves, beside stretches of
fast walks. Most of those are walks that ran and found no change on WKWebView screens, a capture
limit outside the scheduler. The rest are gaps with no walk. A per-tick scheduler trace
(`SESSION_REPLAY_TRACE=on`, on `dev/session-replay-holes-probe`) logged every timer fire, touch,
change notice, run-loop mode, app state, layer-change count and the main and capture queues'
lateness. In the six probe runs, every walk gap of 1 s or more with the app active had one of
three causes:
- **Idle backoff.** A walk that finds nothing new doubles the interval up to `maximumInterval`,
  2 s, and the dispatch timer fires about 10 % late, so the gap reaches 2.2 s. A change that no
  touch announces, such as content arriving from the network, waits for the next fire. These are
  7–18 gaps per run on every app; Wonderous (Flutter) always finds no change and sits at 2.2 s.
- **The budget after a slow walk.** The next walk waits until the walk's cost fits the 2 %
  budget, 50 times its duration: 19–35 ms walks on Wikipedia left 0.9–1.6 s gaps.
- **The app's own main thread.** Launch and navigations block it for 0.3–2.8 s, and the tick fires
  when it is free.

The capture queue never started work over 200 ms late in those six runs; round 1 found it can.

## Change

`dev/session-replay-holes-fix`, on top of `dev/session-replay` (`c1fee991`), round 2's three
commits plus a fourth:
- [`c2faf2aa`](https://github.com/williazz/opentelemetry-swift/commit/c2faf2aa): round 3's
  scheduling (`03181336`): each walk schedules the next on the main thread as it ends, the 2 %
  budget fills a bucket of up to 100 ms, and a walk waits only while two captures are pending.
- [`f89ce905`](https://github.com/williazz/opentelemetry-swift/commit/f89ce905):
  `maximumInterval` defaults to 0.8 s instead of 2 s, and the budget's debt is capped at one
  `maximumInterval`, so neither backoff nor the budget holds a walk back past 0.8 s.
- [`55f3ea41`](https://github.com/williazz/opentelemetry-swift/commit/55f3ea41): a walk waits
  only while four captures are pending, not two. Each capture keeps the time it was walked, so a
  starved capture queue delays records, not their timestamps, and walks stay within 0.8 s through
  3.2 s of starvation.
- [`46b20f9f`](https://github.com/williazz/opentelemetry-swift/commit/46b20f9f): past two pending
  captures, walks slow to one per `maximumInterval` instead of waiting, and a walk waits only once
  sixteen are pending, 12.8 s of backlog at that pace.

## Question

Does the change leave no hole over 1 s between walks that the SDK itself chose, outside
backgrounding, on Wikipedia, HackerNewsDemo and Wonderous, and keep pixel diff and time sync?

## Arms

Both arms carry the trace (`4b82f368` on `dev/session-replay-holes-probe` for `before`, and
`daf49499` and `d7542488` on `dev/session-replay-holes-fix-probe` for `after`, which also notes
each walk that waits) and run with
`SESSION_REPLAY_TRACE=on`. The trace changes no scheduling. The `before` builds are round 1's.

| Arm | SDK | Wikipedia build | HackerNewsDemo build | Wonderous build |
| --- | --- | --- | --- | --- |
| `before` | `4b82f368` (`dev/session-replay` + trace) | `cdd38b70` | `6edcbd0f` | `355b57d8` |
| `after` | `921af84e` (this change + trace) | `3e8ed06f` | `5d4de99f` | `a86db515` |

Twenty runs per arm and app, arms interleaved by `drive/batch.py` with seed 47180 for Wikipedia,
47181 for HackerNewsDemo and 47182 for Wonderous, two workers per app, the three apps at once.
The run ids are `wku*`, `hnu*` and `wdu*`. Scenarios: `wikipedia-v1`, `tour-v1` and
`scenario-wonderous.json`; replay on with defaults, touches recorded, text and images unmasked.

## Metrics

From `eval/trace_holes.py` (on `dev/session-replay-holes-fix-probe`), per run:
- **Primary, holes:** `sdk_holes`. A walk gap is the time between two consecutive walk starts,
  counted only when both walks ran with the app active and no start or stop came between them. Its
  SDK part subtracts the firing tick's lateness beyond 15 % of its delay: up to 15 % is the
  dispatch timer's leeway and is the SDK's, beyond it the app's main thread held the tick. A hole
  is an SDK gap of at least 1000 ms. Also `sdk_gap_ms_max`, `gaps_over_1s` (wall clock) and
  `main_thread_gaps_over_1s`.
- **Fidelity, pixel diff:** step viewer pixel diff in motion and still windows
  (`motion_score.py --viewer step`).
- **Fidelity, time sync:** `lag_ms_p50`, the median lag of the replay's screen transitions behind
  the video's (`score_run.py`, replay time minus video time). Wonderous's replay is one Flutter
  placeholder with no screens to match, so it has none.
- **Cost:** main-thread share and ms per walk.
- **Reported, not deciding:** recording holes, a video change followed by no new record for 1 s or
  more, split by whether walks ran in between.

Per arm: p50 with the order-statistic 95 % CI. The effect is `after` minus `before`, the
difference of medians with a 95 % bootstrap CI (10,000 resamples, seed 47800). No means and no
outlier removal. A failed run, or one without trace records, is retried once under a new id.

## Decision rule

Merge `c2faf2aa`, `f89ce905`, `55f3ea41` and `46b20f9f`, without the trace, into
`dev/session-replay` if all three hold:
- **Holes:** no `after` run on any app has an SDK hole: `sdk_holes` is 0 in all 60.
- **Pixel diff:** on each app, the step pixel diff effect's CI upper bound is at most +1.0 pp, in
  motion and in still windows.
- **Time sync:** on Wikipedia and HackerNewsDemo, the `lag_ms_p50` effect's CI upper bound is at
  most +100 ms.

## Expected answer

1. **No SDK holes after.** All 60 `after` runs have `sdk_holes` 0 and `sdk_gap_ms_max` of
   870–990 ms. Every `before` run has at least 5, mostly 2.0–2.2 s idle-backoff gaps.
2. **Main-thread holes remain.** `main_thread_gaps_over_1s` stays at 0–3 per run in both arms on
   HackerNewsDemo and Wikipedia: the change can't walk while the app blocks its main thread.
3. **Fidelity holds.** Both pixel diff effects stay within ±1 pp with CI upper bounds at most
   +1.0 pp, and the lag effects stay within ±100 ms.
4. **Cost rises with walk count.** Walks per run rise 15–45 %, main-thread ms per walk holds
   within 0.6 ms, and main-thread share rises by under 0.2 pp, staying under 1 %.
