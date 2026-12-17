# Amendment 2: R1 follows Instruments where it can

Amends [agent-launcher.md](agent-launcher.md) and [amendment 1](agent-launcher-amendment-1.md), whose text is unchanged. Written after device row 27 (seeds 11–20) and before its re-run.

## Defect

R1 asks that each `(kind, scope, name)` appear in every run of an arm. Some signals report events the app produces only sometimes. In row 27, `apphang` `app.jank` appeared in 30 of 30 manual launch-cold and network runs and in 27 of 30 launcher runs: a one- or two-frame hitch on `Settings` about 6–7 s in. Those recordings had no Hitches instrument, so nothing can tell a missed hitch from a hitch that never happened.

## Change

1. **Recordings.** On a device, `launch-cold` records with `device-launch-frames` and `network` with `device-network-frames`: their previous recipes plus the Hitches instrument.
2. **R1 for truth-backed signals.** For `app.jank`, when every run of both arms in a scenario has a Hitches table, R1 compares each run with Instruments instead of requiring the event in every run. A run agrees when `app.jank` is present exactly when Instruments recorded at least one hitch in the app. The arm passes when it has no more disagreeing runs than `manual`. Both arms' agreement counts are reported. Scenarios without a Hitches table keep the every-run rule.
3. **Everything else is unchanged:** R2–R5, their bars and the scoring of other signals.

## Runs

Row 27 is re-run fresh on Anam's iPhone at n = 10: seeds 21–30, the same five scenarios and the two arms, with the arm order alternating by round. The seed 11–20 runs don't count toward it and are reported as measured. Harness-voided runs are re-run in place and reported.

A missed hitch, meaning a run where Instruments records a hitch and the agent arm emits no `app.jank` while `manual` agrees with Instruments in the same scenario, is reported as a detection gap whatever the verdict.
