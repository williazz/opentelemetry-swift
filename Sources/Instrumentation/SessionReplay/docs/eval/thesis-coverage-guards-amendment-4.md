# Amendment 4: Swiftfin A/A, attribution and launch cost before fixes 3–5 merge (REV-7480)

Written and committed before any run it governs: the Swiftfin round g345s and the launch benchmark.
The gates of amendment 2 and the labelling rule of amendment 3 stand, except where this file replaces
them. g3, g4 and g345 stay recorded as failures.

## Why

g345 failed Swiftfin lag p50 by its CI upper bound: +30.3 ms [−14.0, +109.5] against +100 ms, at
kept n = 14 base and 11 new. Three signals in that round aren't yet shown to be noise:

- **Exclusions.** 9 new runs were excluded against 6 base, which could mean a slower early launch.
  Every excluded run stayed on the launch screen because its first Connect tap didn't open the sheet.
- **Slow runs.** Two new runs' lag p50s (240 and 284 ms) sit above every base run.
- **Hidden screens.** connect (+3.4 pp), connect-start (+2.4), search (+1.0), item (+0.95) and media
  (+0.9) are worse in the new arm. The median-of-screens statistic hides them.

## Scenario fix

Runner `drive/run.py` and `eval/apps/swiftfin/scenario-swiftfin.json` at 56598b95 on
`dev/session-replay-eval-swiftfin-wait`. Both arms get the same fix.

- Before the first Connect tap, the runner polls the device's UI hierarchy until an enabled
  `Connect` button whose frame contains the tap point is present, for up to 20 s.
- After the tap, it polls for up to 4 s for the `Connect to server` heading. If the heading doesn't
  appear, it taps once more.
- Each touch is recorded as a step, so touch alignment still matches every touch. Retries are listed
  in run.json as `retried_steps` and are reported per arm.

## Round g345s (Swiftfin only)

One round, all arms interleaved, seed 51696, fresh run names `g345s*`, at most 2 concurrent Revyl
sessions.

| Arm | SDK | Viewer bundle | Runs |
|---|---|---|---|
| A1 | c56841cc (base) | 1acf9728 | 20 |
| A2 | c56841cc (base) | 1acf9728 | 20 |
| F3 | 9d1d8657 (base + fix 3) | 1acf9728 | 12 |
| F34 | e94615c3 (base + fixes 3, 4) | 2392aeed | 12 |
| F345 | b1c17bbe (base + fixes 3, 4, 5) | 9d5064f9 | 20 |

A1 serves as the base for both the A/A and the attribution. That isn't double-counting: no
statistic uses A1 and A2 together as a base. F345 runs at n = 20, above the Captain's 12, because it
carries the lag and five-screen gates.

Scorer: `score_run.py` and `guard_compare.py` at 44bd22e1 on `dev/session-replay-coverage-app`.
That is amendment 3's labeller plus `--screen`, which reports a named screen's own effect (new
median minus base median over the kept runs reaching it) with the same 10,000-resample bootstrap.
The launch-screen exclusion is unchanged, with no replacements. If more than 20 % of any arm is
excluded, the round is reported as a scenario failure and nothing merges.

## Statistics

- **A/A:** A2 against A1, lag p50 with its CI. If the CI upper bound exceeds +100 ms, Swiftfin lag
  can't resolve the bar at this n. It is then reported, not gated, for Swiftfin. Otherwise it stays a
  gate.
- **Merge comparison:** F345 against A1.
  - Lag p50 CI upper bound ≤ +100 ms, unless the A/A made Swiftfin lag report-only.
  - Per-screen pixel diff: the app median of screens ≤ +0.5 pp as before. In addition, each of
    connect, connect-start, search, item and media must have a CI upper bound ≤ +0.5 pp on its own.
- **Attribution:** for each of the five screens, the effect and CI of F3 − A1, F34 − F3 and F345 −
  F34.
  - A screen that fails the merge comparison is owned by the first step, in fix order, whose own CI
    upper bound on that screen exceeds +0.5 pp.
  - If no single step exceeds it, the owner is the step with the largest point effect on that screen.
- **Reported only:** main-thread ms per minute, bytes per minute and retries per arm.

## Launch cost (same Mac)

The same-Mac capture benchmark gets two launch measures, base c56841cc against full stack b1c17bbe.
Each alternation starts from a fresh capture source and fresh fixture view tree, with no warm caches.

- **First walk:** the duration of that alternation's first `UIKitCaptureSource.capture` walk.
- **Launch main-thread:** total time the SDK spends on the main thread in the first 2 s after
  session replay starts.

Method: 20 alternations, base and stack interleaved, on one Revyl Mac. The effect is the ratio of
the stack's median to the base's, with a 10,000-resample percentile bootstrap CI over alternations.

Gate, the same rule as amendment 2's per-walk benchmark: a measure fails when its ratio exceeds 1.10
and its CI excludes 1. A failing measure means the stack is optimised before it merges.

## Decision

- **All gates pass:** fixes 3, 4 and 5 merge in order through `Scripts/fork/ci-overlay.sh`, as
  amendment 3 describes.
- **A screen fails:** its owning fix comes out of the stack. The remaining fixes are rebuilt in order
  on the base, rerun through their fork CI, and merge in order. A fix built on a removed fix is
  rebuilt without it.
- **Lag or launch cost fails:** the failure is reported and nothing merges. A failure that can be
  pinned on one fix is reported with that fix named.
