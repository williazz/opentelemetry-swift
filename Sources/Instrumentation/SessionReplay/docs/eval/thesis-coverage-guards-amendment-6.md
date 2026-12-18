# Amendment 6: the Captain's ruling on g345s and per-screen A/A calibration (REV-7480)

Written after g345s and the amendment-5 benchmarks, to record a Captain ruling made after the data.
**It is not a preregistered rule.** Section 3 is a standing rule for every guard round from now on.

## 1. The literal verdict under amendment 4

Round g345s (Swiftfin only, seed 51696, scorer 44bd22e1 with the `--screen` fix eb101dc2) had no
exclusions and no retried steps in any arm. Kept runs: A1 20, A2 20, F3 12, F34 12, F345 20.

Pixel effects are in pp, lag in ms, each with its 95 % CI.

| Comparison (n) | Lag p50 | App pixel | connect | connect-start | search | item | media |
|---|---|---|---|---|---|---|---|
| A2 vs A1, A/A (20/20) | −6.75 [−44.0, +36.0] | +0.01 [−0.01, +0.056] | +0.04 [−0.06, +0.075] | 0 [−0.01, +0.01] | +0.035 [−0.16, +0.15] | −0.43 [−0.99, +1.03] | −0.27 [−3.22, +2.50] |
| F345 vs A1, merge (20/20) | −32.75 [−67.75, +26.25] | −0.019 [−0.07, +0.01] | −0.023 [−0.063, +0.050] | 0 [0, +0.01] | +0.015 [−0.14, +0.125] | −0.52 [−1.02, +0.97] | −0.26 [−2.38, +1.32] |
| F3 vs A1 (20/12) | −18.5 [−101.75, +55.75] | +0.003 [−0.035, +0.03] | −0.025 [−0.08, +0.065] | 0 [0, +0.01] | +0.115 [−0.12, +0.32] | +0.49 [−1.00, +1.60] | −0.65 [−5.46, +1.19] |
| F34 vs F3 (12/12) | −24.0 [−115.75, +78.0] | −0.003 [−0.021, +0.036] | +0.043 [−0.055, +0.10] | 0 [−0.01, 0] | −0.27 [−0.51, 0] | 0 [−1.35, +1.05] | −0.81 [−5.53, +4.19] |
| F345 vs F34 (12/20) | +9.75 [−66.25, +84.25] | −0.035 [−0.07, +0.003] | −0.04 [−0.09, +0.04] | 0 [0, +0.01] | +0.165 [−0.03, +0.29] | −1.00 [−1.35, +0.55] | +1.20 [−0.35, +6.36] |

Read literally, amendment 4 gives this verdict:

- Lag stays gated, because the A/A upper bound is +36 ms.
- The merge comparison passes lag, the app median, connect, connect-start and search.
- It fails item (upper +0.97) and media (upper +1.32).
- Fix 3 is the first step whose own upper bound exceeds +0.5 pp on those screens (item +1.60,
  media +1.19), so it owns both failures and would come out of the stack.

## 2. Amendment-5 results

| Measure | Result | Verdict |
|---|---|---|
| Fix 3 coverage re-check on the optimised head (cb3o, n = 10 per arm) | Primary −34.33 pp, guard −0.10 pp, 0 private-arm leaks | Pass |
| Pooled launch benchmark, first walk (c56841cc → 0d6d1867, 2 sessions × 20 alternations) | 1.014 [0.887, 1.196] | Pass |
| Pooled launch benchmark, launch main-thread | 1.084 [0.939, 1.124] | Pass |
| Pooled launch benchmark, per-walk | 1.052 [1.006, 1.122] | Pass |

## 3. The Captain's ruling (2026-12-08 20:47Z, after the data)

> "On item and media, A/A on identical builds already exceeds the +0.5 pp bar (CI upper +1.03 and
> +2.50). That's the same principle I set for lag: if A/A shows a guard can't resolve its bar on a
> screen, the screen is reported, not gated. Both point effects are negative, and the stack's CIs
> are narrower than the A/A's."

Under that ruling, item and media are reported, not gated, for Swiftfin in g345s, and fixes 3, 4
and 5 merge in order. The literal verdict in section 1 stays on record beside it.

## 4. Standing rule: calibrate every per-screen guard by A/A first

From now on, every guard round that gates per-screen pixel diff first runs an A/A on that app:
the base build against itself, at the round's n, with the round's scenario and scorer. The
amendment that registers the round lists each screen whose A/A CI upper bound exceeds the bar as
reported-only for that app, and gates only the remaining screens and the app median. The A/A runs
and that list are committed before the round's first run. Lag follows the same rule: when the
A/A's lag CI upper bound exceeds its bar, lag is reported-only for that app.
