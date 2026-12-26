# Results: renderer colours for GPU placeholders (REV-7491)

Preregistered in [thesis-surfaces-colours.md](thesis-surfaces-colours.md) (8dc9b3d5). The fixture was run as fk01–fk20, seed 49780: D3 build b6bfb5ea (568ed109) against K build 84b69b9e (ec2eef4e). Scoring used viewer 1efac3c7. All 20 runs are valid, n = 10 per arm.

## Fails on the lag guard

| Measure (K − D3) | Estimate | 95 % CI | Bar | Verdict |
| --- | --- | --- | --- | --- |
| `sprite` per-screen (primary) | −71.9 pp | [−71.9, −71.9] | upper < 0 | pass |
| Other-screen per-screen | 0.00 pp | [−0.02, +0.01] | upper ≤ +0.5 pp | pass |
| All frames | −5.0 pp | [−7.7, −2.7] | upper ≤ +0.5 pp | pass |
| Lag | −51 ms | [−232, +124] | upper ≤ +100 ms | **fail** |
| Bytes per minute | 9.72 against 9.88 KB/min | −0.16 [−0.32, −0.03] | ≤ 1.10× D3 | pass |
| Same-Mac main-thread share | 0.053 % against 0.052 % | +0.001 pp [−0.005, +0.006] | blocks above +0.5 pp with CI excluding 0 | pass |

- `sprite` falls from 82.3 % to 10.4 % in every run. K sends the scene's teal (`#00c3d0`) as the placeholder's `bg`, where D3 sends none.
- Lag, per run, spans −30 to −440 ms in K and −50 to −334 ms in D3, a 300 ms spread in each arm. The fixture has had no A/A round to calibrate this guard, which CREW.md now requires before a guard round.
- Cloud main-thread share, reported only: +0.04 pp [−0.02, +0.10].

Nothing merges. The default path this change builds on failed its own rule 1 rerun ([results-surfaces-r3.md](https://github.com/williazz/opentelemetry-swift/blob/9752da59/Sources/Instrumentation/SessionReplay/docs/eval/results-surfaces-r3.md)).

## Amendment 1: fixture lag A/A, lag guard can't resolve

Amendment 1 (5ea33297) is the Captain's ruling, made after the data. It was committed before the A/A run: fa01–fa20, seed 49790, A1 and A2 both D3 build b6bfb5ea. All 20 runs are valid, n = 10 per arm.

| Arm | Per-run lag p50, ms (sorted) |
| --- | --- |
| A1 | −429, −337, −337, −288, −280, −256, −237, −141, −127, −62 |
| A2 | −1082, −610, −248, −198, −167, −135, −122, −108, −25, −24 |

A2 − A1 lag: +117 ms, 95 % CI [−116, +214]. The upper bound is above +100 ms, so the fixture's lag guard can't resolve a 100 ms difference at n = 10. Lag is reported only (K − D3: −51 ms [−232, +124]), and rank 1 passes: its primary and every other guard passed.

Rank 1 (ec2eef4e) contains the round-3 default path (568ed109), because the GPU placeholders it colours come from that path. It merges onto `dev/session-replay` after the default path passes amendment 2 of [thesis-surfaces-r3.md](thesis-surfaces-r3.md), or together with it.
