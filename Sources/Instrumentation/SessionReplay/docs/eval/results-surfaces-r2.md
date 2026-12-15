# Results: GPU surfaces in session replay, round 2 (REV-7491)

Rule 1 fails, so nothing merges. The default path regresses GPX Tracker's map by +12.3 pp. The scenario switches GPX Tracker to Apple Satellite, and the viewer paints every map without a camera as light land. Round 1's walk of MKMapView's internal views happened to paint satellite mode dark grey. Rule 2's snapshot primary passes on 4 of 4 apps but fails one guard: fixture lag, whose CI upper bound is +169 ms. Rules 3 and 5 pass.

The preregistration is [thesis-surfaces-r2.md](thesis-surfaces-r2.md), committed at 99b05d6f before any run.

## Builds and runs

| Arm | SDK | Launch settings |
| --- | --- | --- |
| A | 750fb13b (round-1 builds) | eval profile |
| D | dd5a9a5f | eval profile |
| M | dd5a9a5f | `SESSION_REPLAY_MAPS=camera` (GPX Tracker) |
| B | 5092cac6 | `SESSION_REPLAY_SURFACES=blurred` |

- **Setup:** iPhone 18 Pro Max simulators, seed 49752, 4 workers, 170 runs, no infra failures.
- **Scoring:** viewer 93e14c98 at 30 fps with OSM tiles. Rule 5 also scores the A runs with 2f430817.
- **Invalid runs:** five did not show a surface screen for 2 s.
  - Organic Maps: oy08 (D) and oy21 (B).
  - VLC: vy26 (D).
  - Swiftfin: sz14 (A) and sz29 (A).
- **Top-ups:** not run. Neither failing verdict can change, because GPX Tracker and the fixture have their full n. The arms below have 8 to 10 valid runs.

## Rule 1: default path, D − A

The table shows each effect in pp with its 95 % bootstrap CI. Lag is in ms. Bytes is D's median over A's.

| App | n A/D | Surface | Other | All frames | Lag | Bytes | Verdict |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Organic Maps | 10/9 | −0.66 [−0.99, −0.66] | 0.00 [0.00, 0.00] | −1.58 [−1.91, −1.37] | −1 [−42, 42] | 0.98× | pass |
| VLC | 10/9 | 0.00 [−0.02, 0.02] | 0.00 [0.00, 0.01] | +0.09 [−0.11, 0.34] | 0 [−32, 31] | 1.00× | pass |
| Swiftfin | 8/10 | −26.6 [−97.4, −26.6] | 0.00 [−0.04, 0.01] | −5.23 [−6.96, −1.74] | +51 [−91, **167**] | 0.98× | **fail (lag)** |
| GPX Tracker | 10/10 | **+12.3 [12.0, 18.8]** | 0.00 [−0.01, 0.00] | +2.94 [−0.97, **5.20**] | −7 [−78, 71] | 1.01× | **fail** |

- **Swiftfin's lag:** this bound rests on 8 A runs and may move with top-ups.
- **GPX Tracker's surface:** this failure is a real regression.
  - Per-frame medians over all map frames are equal: A 53 %, D 52.5 %.
  - The gap comes from the long satellite hold: A 65 %, D 93 %.
  - D sends the map as a placeholder (`k: p`, `lb: map`, `bg: ffffff`) and never updates it when the map type changes. Viewer 93e14c98 fills a map that has no camera with land (`#f2efe9`) against satellite imagery.
  - A walked MKMapView's subviews. In satellite mode one of them carries a dark grey background, which is closer to the imagery.
- **Fix candidate:** send the map type on the placeholder, and have the viewer fill satellite and hybrid maps with a dark imagery tone. Both pieces are additive. It needs a key agreed with REVL-47768 and a new preregistered round.

## Rule 2: snapshots, B − A (fixture B − D)

| App | n | Surface | Other | Lag | Bytes/min (B) | Verdict |
| --- | --- | --- | --- | --- | --- | --- |
| Organic Maps | 10/9 | −1.75 [−1.76, **−0.53**] | 0.00 [−0.01, 0.00] | +10 [−36, 44] | 334 | pass |
| VLC | 10/10 | −0.59 [−4.57, **−0.40**] | 0.00 [0.00, 0.11] | −3 [−53, 39] | 261 | pass |
| Swiftfin | 8/10 | −26.6 [−97.4, **−26.6**] | −0.01 [−0.55, 0.00] | +8 [−114, 61] | 298 | pass |
| Fixture (B − D) | 10/10 | −2.37 [−2.39, **−2.34**] | n/a | +29 [−40, **169**] | 33 | **fail (lag)** |
| GPX Tracker (guards) | 10/10 | −22.1 [−22.8, −21.9] | −0.01 [−0.01, 0.09] | +1 [−82, 43] | 99 | pass |

- **Primary:** passes on 4 of 4 apps, against the 3 required.
- **Guards:** fail on the fixture's lag, so rule 2 fails as preregistered.
  - The fixture's per-run lag is noisy: D's runs alone range from −429 ms to +19 ms.
  - The fixture has few text changes for lag to anchor on.
- **Same-Mac blocker: passes.** This is the fixture at 5092cac6 on one Revyl Mac, ABAB, 10 runs per arm, 40 s each.

  | | Base (placeholder) | Fix (blurred) |
  | --- | --- | --- |
  | Median main-thread share | 0.054 % | 0.13 % |
  | Bytes | 3.5 KB/min | 36.8 KB/min |
  | Snapshots per run | — | 6 |

  Fix − base is +0.077 pp, 95 % CI [+0.068, +0.098], against a +0.5 pp limit.
- **Where B helps:** on the fixture, video.layer goes from 35.8 to 17.8, video.avkit from 30.8 to 16.6, sprite from 82.3 to 14.3, and scene from 8.8 to 4.1. On Organic Maps, location-disabled goes from 36.3 to 2.2 and map from 52.0 to 10.4.
- **Where B hurts:**
  - Fixture metal goes from 69.6 to 78.0, and the fixture's maps from 14.3–14.5 to 18.8–22.2. A still frame of a moving surface beats a placeholder only while the surface holds still.
  - Organic Maps' place screen goes from 10.7 to 51.4, where a stale map snapshot shows behind the sheet.
  - Fixture opengl does not move (82.6), which suggests the GL snapshot is not taking effect.
- **Swiftfin:** B equals D. The player gain comes from the transparent placeholder, not from snapshots.

## Rule 3: map camera, M − A, GPX Tracker

| | Value | Bound |
| --- | --- | --- |
| Map screen | −11.9 [−19.8, −11.6] pp | upper < 0 |
| Other screens | +0.19 [0.18, 0.21] pp | ≤ +0.5 |
| Lag | +10 [−68, 86] ms | ≤ +100 |
| Bytes | 79 KB/min | ≤ 400 |

Rule 3 passes. The opt-in `privacy.maps = .camera` works, even though the default placeholder regresses.

## Rule 5: viewer, new − old on A runs

| App | Effect (pp) |
| --- | --- |
| Organic Maps | −0.05 [−0.055, −0.045] |
| VLC | 0.00 [0.00, 0.00] |
| Swiftfin | 0.00 [0.00, 0.06] |
| GPX Tracker | 0.00 [0.00, 0.00] |

Every CI is within ±0.1 pp, so rule 5 passes.

## Cloud main-thread share (reported, not gated)

| Comparison | Organic Maps | VLC | Swiftfin | GPX Tracker | Fixture |
| --- | --- | --- | --- | --- | --- |
| D − A | −0.01 pp | +0.04 pp | +0.02 pp | −0.01 pp | — |
| B − A | 0.00 pp | +0.10 pp | −0.01 pp | +0.09 pp | +0.16 pp (B − D) |

## Predictions checked

| Prediction | Outcome |
| --- | --- |
| D − A within ±0.5 pp on Organic Maps, VLC and GPX Tracker | Held on Organic Maps and VLC. **Wrong** on GPX Tracker: +12.3 pp, from satellite mode. |
| Swiftfin's player improves by about 30 pp | Held: −26.6 pp. |
| B lowers surface diff on every app | Held at the per-screen level, but metal, fixture maps and Organic Maps' place screen got worse. |
| Same-Mac cost below +0.3 pp | Held: +0.077 pp. |
| M − A about −10 pp on GPX Tracker | Held: −11.9 pp. |
