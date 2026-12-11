# Results: MAUI's window overlay as a drawn placeholder (round mo1)

Preregistered in [thesis-maui-overlay.md](thesis-maui-overlay.md) (a52595bd) before any run. Fix 9a31d64a.

## Outcome

**Merged by the Captain's post hoc ruling** (below). The primary passed; two preregistered per-screen guards failed, one
because it measured a blank base and one at a reach too small to test its bar. Coverage and the benchmark passed.

## Runs

All 90 tours succeeded, none excluded by the launch-screen rule, no infra retries. Builds: dotnetconf B 8774ab27, N
2b5dae09; Pixy B 119b5c6e, N a17bafbf (eval-ci, traced SDKs d801b478 and befd2064); coverage `cb` 0184e209, `cn`
0fee35bb. Viewer 7c2a14d4.

## Gates

| Gate | N − B1 | B2 − B1 (A/A) | Verdict |
|---|---|---|---|
| dotnetconf text recall (primary) | +1.0 [1.0, 1.0] | 0 [0, 0] | pass |
| dotnetconf per-screen pixel diff | +1.6 to +3.1 pp on about, home, sessions, settings, speaker; −0.6 to −1.8 pp on community, schedule, speakers | all within ±0.25 pp | fail as preregistered; reported only by ruling |
| Pixy per-screen pixel diff, `timeline` | −0.18 pp [−1.10, +1.04], n = 6/6 | [−1.61, +0.18] | fail as preregistered; reported only by ruling |
| Pixy other gated screens (flags, logger, settings, welcome) | upper ≤ +0.34 pp | | pass |
| Lag | dotnetconf: no lag in B (no screen agreement); Pixy −50 ms [−150, +117] | Pixy [−159, +146] | reported only |
| Coverage cb3, drawn-view regions | +0.00 pp [0.00, 0.00] | | pass |
| Coverage cb3, other regions | +0.00 pp [0.00, 0.00] | | pass |
| Same-Mac benchmark | ratio 1.081 [0.932, 1.246] | | pass |

Reported only: dotnetconf screen agreement +0.983 [0.977, 0.988]; run-level motion pixel diff, medians B1 0.0501, B2
0.0493, N 0.0711, against 0.0689 at the pre-regression baseline c614f6f2 (eval-ci `baseline-c614f6f2.json`).

## Captain ruling, post hoc (2026-12-11 00:13Z)

The Captain ruled both guard failures structural, not noisy, and ruled the merge, with one offline check first.

- **dotnetconf per-screen guard: invalid as preregistered.** A guard on the target app against a base that replays one
  blank sheet measures pixelmatch's bias toward grey, not regressions. For a regression fix the reference is
  last-known-good: run-level motion pixel diff 0.071 against 0.069 at c614f6f2, with text recall 1.0 and screen agreement
  0.98. The per-screen numbers above are reported only.
- **Pixy `timeline`:** 6 reaching runs per arm cannot move a 0.5 pp bar either way. Accepted only with wire evidence
  that the change never fires on Pixy.

**Offline check (mo1 Pixy wire, no sessions).** The wire carries no class names, so the check compares `lb:"drawn"`
wireframes by count and frame size.

- Drawn wireframes per snapshot: B1 vs B2 KS p = 1.000, B1 vs N p = 0.970, B2 vs N p = 0.988 (Mann–Whitney 0.94,
  0.57, 0.62). Per mutation: KS p = 1.000 for every pair.
- Drawn wireframes per run: B1 360–763, B2 333–769, N 320–762, bimodal in every arm by whether the run reached
  `year_report`.
- Full-window drawn wireframes (the overlay's signature): 0 in every arm.
- Share of drawn wireframes whose size appears in all three arms: B1 0.992, B2 0.990, N 0.992.
- The only visible difference: in N runs 07 and 21 the `year_report` grid (228 and 252 cells) arrived in a full
  snapshot at 116–117 s rather than a mutation, because the 60 s keyframe or the screen-change snapshot landed on it.
  Every other run that reached the screen carries the same cells as a mutation at 112–124 s (B1 run 18: 228 cells at
  116 s).

The distributions are indistinguishable, so the change does not fire on Pixy.
