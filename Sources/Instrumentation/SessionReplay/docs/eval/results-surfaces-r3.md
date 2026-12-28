# Results: GPU surfaces in session replay, round 3 (REV-7491)

Preregistered in [thesis-surfaces-r3.md](thesis-surfaces-r3.md) (db3afedd, amended in 847172f7). Scored with viewer 1efac3c7.

## Rule 1 rerun, default path (D3 − A), GPX Tracker: fails

20 runs, gz01–gz20, seed 49760: A build 0a1443cc against D3 build f3c0e4f3 (SDK 568ed109). All 20 runs exited 0 and are valid, n = 10 per arm.

| Measure | Estimate | 95 % CI | Bar | Verdict |
| --- | --- | --- | --- | --- |
| Map (surface) per-screen | −6.6 pp | [−7.0, +19.2] | upper ≤ +0.5 pp | fail |
| Other-screen per-screen | −0.10 pp | [−0.14, −0.07] | upper ≤ +0.5 pp | pass |
| All frames | +2.0 pp | [−1.0, +33.6] | upper ≤ +0.5 pp | fail |
| Lag | −35 ms | [−103, +38] | upper ≤ +100 ms | pass |
| Bytes per minute | 64.8 against 68.1 KB/min | — | ≤ 1.10× A | pass |

Cloud main-thread share, reported only: +0.05 pp [+0.02, +0.07].

**The A arm is bimodal.** On the map, six A runs score 64–65 pp and four (gz11, gz12, gz14, gz20) score 23–53 pp, with all-frames 19–24 pp against 53–64 pp. Nine of ten D3 runs score 57–58 pp on the map; gz04 scores 22 pp. The CI's upper bounds come from those low A runs, not from D3's spread.

What the low A runs aren't:

- **Map type.** Sampled map frames are satellite in 1–3 of 10 in every run of both arms.
- **Wire content.** They send the same records and image resources as the high A runs (99–104 records, 11 images).
- **Fill colour.** Over satellite frames, a `#515151` fill (A's map background in some full snapshots) mismatches 66.6 % of pixels against `#736b5c`'s 63.1 %.

In 5 s buckets, the arms score alike over shared segments (gz02 A: 53, 77, 91, 53, 23, 65, 64, 64, 15; gz01 D3: 52, 76, 52, 23, 60, 61, 66, 13). The low A runs are longer (100–126 s against 83–95 s) and spend more of their map time in a state that scores 14–24 pp, which pulls their per-run median down. That points at scenario timing, but it is not settled, and the preregistered rule fails either way.

## Swiftfin lag

REVL-49686's g345s Swiftfin A/A has not reported. The Swiftfin lag stays undecided.

## Outcome

The default path does not merge. The map camera (6fa248fa) and the viewer (cef7e4b8) merged earlier on their own rules.

## Amendment 2: rule 1 in scripted windows, passes on both apps

Preregistered in amendment 2 of [thesis-surfaces-r3.md](thesis-surfaces-r3.md) (7c162cfe) before any run. Scored with viewer 1efac3c7, analyzed with `analyze_capped.py`.

**GPX Tracker:** gw01–gw20, seed 49800. A build 0a1443cc, D3 build f3c0e4f3. All runs are valid, n = 10 per arm.

| Measure (D3 − A) | Estimate | 95 % CI | Bar | Verdict |
| --- | --- | --- | --- | --- |
| Map per-screen | −7.1 pp | [−7.7, −6.2] | upper ≤ +0.5 pp | pass |
| Other-screen per-screen | −0.13 pp | [−0.17, −0.08] | upper ≤ +0.5 pp | pass |
| All frames | −7.0 pp | [−7.9, −5.9] | upper ≤ +0.5 pp | pass |
| Lag | −27 ms | [−105, +38] | upper ≤ +100 ms | pass |
| Bytes per minute | 75.6 against 73.2 KB/min (1.03×) | — | ≤ 1.10× | pass |

**Swiftfin:** sw01–sw20, seed 49770, plus top-ups sx01–sx03, seed 49771. A build 7ea5ad5c, D3 build 50ef3af7 (568ed109). Three runs were invalid because the player showed for under 2 s: sw07 and sw18 (A), sw17 (D3). That leaves n = 10 per arm. Every run found the Connect button on its first wait.

| Measure (D3 − A) | Estimate | 95 % CI | Bar | Verdict |
| --- | --- | --- | --- | --- |
| Player per-screen | −13.8 pp | [−42.6, −2.0] | upper ≤ +0.5 pp | pass |
| Other-screen per-screen | +0.20 pp | [−0.10, +0.26] | upper ≤ +0.5 pp | pass |
| All frames | −6.0 pp | [−9.2, −1.9] | upper ≤ +0.5 pp | pass |
| Lag | −65 ms | [−175, +45] | upper ≤ +100 ms | pass |
| Bytes per minute | 306.5 against 316.5 KB/min (0.97×) | — | ≤ 1.10× | pass |

Cloud main-thread share, reported only: GPX Tracker +0.04 pp [+0.02, +0.08], Swiftfin +0.19 pp [−0.08, +0.37].

Rule 1 passes on both apps, so the default path merges onto `dev/session-replay` per CREW.md. Rank 1 merges with it, since it passed under its own amendment ([results-surfaces-colours.md](results-surfaces-colours.md) on `dev/session-replay-surface-colours`).
