# Amendment 7: the stacked guard round g12 for follow-up fixes 1 and 2 (REV-7480)

Written and committed before any run it governs: the A/A runs, round g12, the coverage rounds `cm1`
and `cm2`, and the capture benchmark. The gates of amendment 2 stand except where this file replaces
them; amendment 6's standing rule applies.

## Arms

| Arm | SDK | Viewer bundle |
|---|---|---|
| A1 | 96072e22, the `dev/session-replay` head (base) | v1cp |
| A2 | 96072e22 (base) | v1cp |
| F1 | `dev/session-replay-fix-materials` at this amendment's commit: base + fix 1 | v1cp |
| F12 | `dev/session-replay-fix-masks` at its thesis commit: base + fixes 1 and 2 | v1cp |

v1cp is viewer `dev/session-replay-viewer-clip-path` 85b4a745: f2f99585 plus the `cp` clip. It draws
records without `cp` exactly as f2f99585, so one viewer scores every arm.

## Apps and runs

Wikipedia, Swiftfin and Pocket Casts, 10 runs per arm (CREW.md's minimum; amendment 2's 20 would take
the round past 7 hours under the 2-session cap), seed 51732, fresh run names `g12*`, at most 2
concurrent Revyl sessions for the whole thread, coverage rounds included. Runner and scenarios as in
g345s (`dev/session-replay-eval-swiftfin-wait` 56598b95), scorer `score_run.py` and `guard_compare.py`
at eb101dc2. Launch-screen exclusions and the Swiftfin 503 top-up rule of amendment 3 apply; more than
20 % of any arm excluded is a scenario failure and nothing merges.

## Order

1. **A/A**: A1 and A2 interleaved, all three apps. For each app, a screen whose A2 − A1 per-screen
   pixel diff CI upper bound exceeds +0.5 pp is reported-only for that app, and lag is reported-only
   for an app whose A/A lag p50 CI upper bound exceeds +100 ms. That list is committed as an addendum
   to this file before any F1 or F12 run.
2. **Round**: F1 and F12 interleaved, all three apps, against A1's runs.

## Gates

- **Fix 1** (F1 vs A1), for each app: app median of screens CI upper bound ≤ +0.5 pp; each gated
  screen's own CI upper bound ≤ +0.5 pp; lag p50 CI upper bound ≤ +100 ms unless reported-only.
- **Fix 2** (F12 vs F1): the same gates.
- **Coverage**: each thesis's primary and coverage guard (`thesis-coverage-materials.md`,
  `thesis-coverage-masks.md`).
- **Capture cost**: the same-Mac per-walk benchmark of amendment 2, F1 against A1 and F12 against F1,
  20 alternations each: a ratio above 1.10 whose CI excludes 1 fails, and the fix is optimised first.
- Reported only: main-thread ms per minute, bytes per minute, retries and exclusions per arm.

## Decision

- **Fix 1 passes:** it merges onto `dev/session-replay` by CREW.md through `Scripts/fork/ci-overlay.sh`.
- **Fix 2 passes:** it merges after fix 1, with the viewer change onto `dev/session-replay-viewer`.
- **A gate fails:** the failing fix, guard and screen are reported. Fix 2 does not merge without fix 1;
  if only fix 1 fails, fix 2 is rebuilt on the base and needs the Captain's ruling before a new round.
