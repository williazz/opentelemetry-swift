# Amendment 3: a rate rule for sporadic signals, and void runs that lose truth

Amends [agent-launcher.md](agent-launcher.md) and amendments [1](agent-launcher-amendment-1.md) and [2](agent-launcher-amendment-2.md), whose texts are unchanged. Written after device rows 27 and 29, and before row 30. Row 30 is the last device row: whatever it shows is the verdict.

## Why

R1 asks that every signal in manual's every-run set be in the agent arm's every-run set. A signal that fires once in some runs and not others, such as a one-frame `app.jank`, fails that rule at n = 10 even between two runs of the same arm. Manual against manual, rows 27 and 29, fails it on launch-cold `app.jank` (10/10 against 8/10).

Amendment 2 tied `app.jank` to Instruments' Hitches table. The two disagree in most runs of both arms (agreement 1–4 of 10), because the SDK's jank and Instruments' hitch are different definitions. That rule is retired.

## Change

1. **R1, sparse signals.** A `(kind, scope, name)` whose manual per-run count has p50 ≤ 1 (0 where absent) passes when the agent arm's presence rate lies inside the Wilson 95 % interval of manual's presence rate, widened by 0.10 on each side (`RATE_MARGIN` in `score/agent_equivalence.py`).
2. **R1, every other signal:** unchanged. It must be in every run of the agent arm exactly when it is in every run of manual.
3. **Amendment 2's Hitches rule is retired.** Launch-cold and network keep the Hitches instrument in their device recipes, reported only.
4. **Void rule.** A run that lost a truth table a gated rule needs is void, not scored as false negatives. `score/lost_tables.py` lists them:
   - `os-signpost-interval` in every scenario;
   - `potential-hangs` in hang and tour-on;
   - `os-signpost` in launch-cold;
   - `time-profile` and `sysmon-process` in tour-on.

   A table counts only when at least half the scenario's runs exported it. Re-run the void run's round and scenario in both arms, in place. Allow at most 3 such re-runs per row, and count and report each. Past 3, the row is scored as recorded, with the remaining voids listed.
5. **Unchanged:** R2–R5, and the harness voids (no sync, a crash outside `crash`).

## Calibration on existing runs

`score/calibrate_r1.py` was run on device rows 27 (seeds 11–20) and 29 (seeds 21–30), manual arm against manual arm.

**A/A, every-run rule against the rate rule:**

| Base → other | Every-run rule | Rate rule, margin 0 | 0.05 | 0.10 | 0.15 |
|---|---|---|---|---|---|
| row 27 → row 29 | fail (launch-cold `app.jank`) | pass | pass | pass | pass |
| row 29 → row 27 | fail (launch-cold `app.jank`) | fail | fail | pass | pass |

The row 29 → row 27 failure at margins 0 and 0.05 is launch-cold `app.jank`: 10/10 against a base of 8/10, whose Wilson interval is [0.49, 0.94].

**Power:** each rate-ruled signal present in at least 4 of the other arm's 10 runs is removed from 4 of them.

| Base | Trials | Caught at 0 | 0.05 | 0.10 | 0.12 | 0.15 |
|---|---|---|---|---|---|---|
| row 27 manual | 37 | 37 | 37 | 37 | 37 | 1 |
| row 29 manual | 38 | 37 | 37 | 37 | — | — |

At 0.10, 74 of 75 trials are caught.

**Blind spot:** the one miss is launch-cold `app.jank` with the base at 8/10 and the other arm dropping from 10/10 to 6/10. The miss occurs at every margin. At n = 10, a Wilson interval on an 8/10 base contains 0.6, so a drop to 60 % of runs goes undetected whenever manual's own rate is about 80 % or lower.

**Reported only, not the verdict:** at margin 0, the launcher arms of rows 27 and 29 pass the rate rule.
- Row 27: launch-cold `app.jank` 8/10 and network `app.jank` 9/10, against manual's 10/10.
- Row 29: launch-cold `app.jank` 7/10 against 8/10, and nav `device.jitter` 9/10 against 10/10.

## Row 30

- **Phone and seeds:** Anam's iPhone, seeds 31–40, using the row 27 binary (app sources unchanged since 8cdb7492).
- **Scenarios and arms:** the same five scenarios and the two arms, with the arm order alternating by round.
- **After each round:** run `score/lost_tables.py <runs>/manual <runs>/launcher` and re-run void runs as above.
- **Scoring:** at this commit. If R1 fails, the report names each failing signal with its rate in both arms.
