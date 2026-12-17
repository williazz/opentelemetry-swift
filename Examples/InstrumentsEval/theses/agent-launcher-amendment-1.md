# Amendment 1: count only the measured process

Amends [agent-launcher.md](agent-launcher.md), whose text is unchanged. Written after simulator rounds 1–3 and before rounds 4–9 ran.

## Defect

`launch-warm` prepares with a `prime` launch: `run.py` launches the app, waits 6 s and kills it, then starts the recording. Every arm's first batch export lands 6.2–6.4 s after its process starts, so whether the prime's batch reaches the collector before the kill is a race. In rounds 1–3 it did in 2 of 3 `autostart` runs and in none of the 6 `manual` and `launcher` runs. The scorer counted those records with the measured process's, and `autostart` failed R3 on `launch-warm` (`eval.tick` p50 16 against manual's [9, 11]).

## Change

`score/agent_equivalence.py` leaves out every record from a process whose `app.start` span began before the recording started, and every OTLP request the fault server received before then from a run that had such a process. In rounds 1–3 this removes exactly the two prime processes: every other process began 0.87 s or more after its recording started, and both primes about 8.4 s before. The rules and their bars are unchanged.

## Rounds

- **Rounds 1–3** are rescored under this amendment and reported only.
- **Gate, rounds 4–6:** seeds 14, 15 and 16, all 14 scenarios, the three arms in the order `manual, launcher, autostart`, then `launcher, autostart, manual`, then `autostart, manual, launcher`. R1–R4 are gated on these rounds alone, n = 3 runs per arm and scenario.
- **Overhead, rounds 7–9:** seeds 17, 18 and 19, `--only tour-on`, the arms rotating as above. R5 uses the 6 `tour-on` runs per arm from rounds 4–9 and compares `autostart` and `launcher` against `manual` with the thesis's budgets, reported against each budget. The device remains R5's gate.
- Harness-voided runs are re-run in place and reported, as before.

## Correction (after device row 29)

As first written, the filter applied to every scenario. On a device, `xctrace --launch` starts the measured process about 0.8 s before the host stamps `record_started_ns`, so the filter dropped the measured process in every scenario except launch-cold. The filter now applies only to scenarios prepared with `prime` (`launch-warm` and its variants), as this amendment intended. Simulator rounds 1–3 score the same under both versions.
