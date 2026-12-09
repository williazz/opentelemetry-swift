# Thesis: animating linked GIFs closes the Data & Privacy pixel gap (REV-7472 g)

Preregistered 2026-12-08, before the batch it governs. Gates follow CREW.md and the Captain's ruling on the asset link: option 1, a content hash plus an eval-only asset store, with `u` for remote images.

## Defect

The Data & Privacy onboarding page shows `onboarding_data.gif`, 320 × 320 pt, 61 frames of 80 ms, looping. The SDK captures it as a still image whenever its frame changes between walks, so the replay shows a few frames at walk times while the recording plays it at 12.5 fps. Billy's ruling: leave GIF capture alone, but link the assets for offline fetching during replay.

## Change

- **SDK** (`dev/session-replay-animated-assets`): an image view whose image answers SDWebImage's `animatedImageFrameCount` (> 1) and `animatedImageData`, read by selector without linking SDWebImage, sends `ai` on its wireframe: `h`, the SHA-256 of the encoded bytes, hashed once per image on the capture queue; `u`, the http(s) URL it loaded from, without credentials; `mt`, the format; and `st`, the epoch millisecond a loop started, from `currentFrameIndex` and the frame delays. `ai` is sent only when image content is captured and is dropped under masking. It is additive: old viewers ignore it.
- **Viewer** (`dev/session-replay-viewer-animated-assets`): with an asset store (`--assets`, `OTEL_SESSION_REPLAY_ASSETS`, or the element's `assets` attribute), an image with `ai` draws the decoded GIF frame due at `now − st` instead of its recorded frame. Without the asset, the recorded frame stays.
- **Store:** `Examples/SessionReplayPlayer/eval/asset_store.py` copies the animated images in the Revyl build artifact into `<store>/<h>.gif`. Nothing is uploaded from the app.

## Arms and batch

`a0` is the control: `dev/session-replay` 34aca253, Wikipedia build fbc7ac8c. `a1` is the change, bab69830 on that base, build 4ad0619a. Each arm gets 12 runs, interleaved, seed 51600, `--workers 2`, scenario `scenario-wikipedia.json`, default SDK settings. Both arms are scored with one renderer, viewer core 61553381 (`v1ai`), with `OTEL_SESSION_REPLAY_ASSETS` set to a store built from build 4ad0619a's artifact. `a0` sends no `ai`, so the store doesn't touch it.

## Gates (all must pass to merge)

1. **Primary:** mean per-run pixel diff over motion samples whose recording frame is labelled `privacy` (the GIF screen), `a1` − `a0` median difference, 95 % bootstrap CI upper bound below 0.
2. **Bytes/min:** median ratio `a1` / `a0` at most +5 %.
3. **Same-Mac benchmark:** `WalkBenchmarkTests` with base 34aca253 against bab69830, 10 interleaved runs each. A rise in mean walk cost of more than 10 % with a CI excluding 1 blocks.
4. **Other screens:** the pixel diff over every other labelled screen, CI upper bound below +0.5 pp.
5. **Lag:** the replay's lag behind the recording, p50 difference, CI upper bound below +100 ms.
6. **Title loss:** runs that never show the Data & Privacy title before the next tap; `a1` may not exceed `a0` at Fisher one-sided α = 0.1.

## Reported, not gated

- Whether every `a1` run sends `ai.h` on the GIF, and whether it equals the SHA-256 of `onboarding_data.gif` in the artifact.
- The renderer's `animatedImages` origin per run.
- `b_ms`, `e_ms`, walks per run, walk p95, session and startup pixel diff.
- Which other eval apps show animated images, and whether each is bundled or remote.

## Result (batch `wai`, seed 51600, 12 runs per arm)

`a0` ran on build version 272ce05c and `a1` on 7ec4f2c3. Every `a1` run sent `ai.h` = `90f9a8f9…`, which is the SHA-256 of `onboarding_data.gif` in the artifact. Each run sent one `st`, which held for as long as the page showed. The renderer loaded all three onboarding GIFs from the store in every `a1` run.

| Gate | Result | Rule | Verdict |
|---|---|---|---|
| 1. Privacy-screen pixel diff | 9.26 → 12.78 %, +3.53 pp [−0.67, +7.25] | upper < 0 | **fail** |
| 2. Bytes/min | ×1.023 | ≤ +5 % | pass |
| 3. Benchmark, 34aca253 → bab69830, 10 interleaved runs each | mean ×0.938 [0.834, 1.033], p95 ×0.939 | not > +10 % with CI excluding 1 | pass |
| 4. Other screens' pixel diff | −0.02 pp [−0.39, +0.69] | upper < +0.5 pp | **fail** |
| 5. Lag p50 | +8.75 ms [−25.75, +173.00] | upper < +100 ms | **fail** |
| 6. Title loss | 1/12 against 0/12, Fisher one-sided p = 0.50 | p ≥ 0.1 | pass |

The round fails. Four `a1` runs (`wai09`, `wai10`, `wai17`, `wai23`) ran on slow simulators: their mean main-thread cost per walk over the whole session was 7.1 to 12.3 ms, against a median of 5.7 ms over the other 20 runs. They also made 4,282 to 7,663 walks per session, against about 8,000 to 10,000 for the rest. These runs reached Data & Privacy late, with `b_ms` from 1.98 to 4.16 s (`wai17` lost the title). That put up to 0.5 s of transition samples at 90 % pixel diff into the screen mean, and it drove the lag upper bound. The change can't explain a slowdown across the whole session: its main-thread work is a few selector calls per GIF view per walk, and the same-Mac benchmark is flat.

Exploratory, not preregistered: once the screen has settled (privacy samples from 1 s after the first one), `a1` is 3.09 % against 4.04 % for `a0`, −0.96 pp [−1.16, −0.83]. The per-run median of privacy samples gives −1.16 pp [−1.23, −1.12].

## Amendment 1 (preregistered 2026-12-08, before batch `waj`)

This amendment governs a new batch with arms, builds and renderer as above: seed 51601, 14 runs per arm, interleaved, `--workers 2`.

- **Primary:** mean per-run pixel diff over privacy-labelled motion samples from 1 s after the run's first privacy sample, until the screen changes. The rule is unchanged: the median difference CI upper bound must be below 0. The original whole-screen mean is reported alongside it.
- **Host-speed exclusion, blind to arm:** a run whose mean main-thread milliseconds per walk over the session (from each record's `st`) exceeds 1.5 × the batch median is excluded from every gate. If an arm keeps fewer than 10 runs, the round fails. Exclusions are listed with their values.
- Gates 2 to 6 are unchanged. They are evaluated on the runs that remain.

## Result of amendment 1 (batch `waj`, seed 51601, 14 runs per arm)

The host-speed rule excluded one run: `waj24` (`a0`) at 8.67 ms per walk, where the cut is 8.34 ms, 1.5 × the batch median of 5.56. That leaves 13 `a0` runs and 14 `a1` runs.

| Gate | Result | Rule | Verdict |
|---|---|---|---|
| 1. Settled privacy-screen pixel diff | 4.10 → 2.98 %, −1.13 pp [−1.23, −1.01] | upper < 0 | pass |
| 2. Bytes/min | ×0.997 | ≤ +5 % | pass |
| 3. Benchmark (from round `wai`) | mean ×0.938 [0.834, 1.033] | not > +10 % with CI excluding 1 | pass |
| 4. Other screens' pixel diff | −0.16 pp [−0.70, +0.71] | upper < +0.5 pp | **fail** |
| 5. Lag p50 | +0.75 ms [−51.50, +34.00] | upper < +100 ms | pass |
| 6. Title loss | 0/14 against 0/13 | p ≥ 0.1 | pass |

Reported only:
- Whole privacy-screen mean: −3.32 pp [−6.39, +0.40].
- `b_ms` p50: 386 → 391 ms.
- Per screen:

| Screen | Effect |
|---|---|
| languages (`onboarding_language.gif`) | −0.67 pp [−0.72, −0.53] |
| topics (`onboarding_puzzle.gif`) | −0.32 pp [−0.39, −0.21] |
| welcome | +1.15 [−0.33, +1.80] |
| explore | +0.26 [−0.99, +1.30] |
| search | +0.21 [−0.10, +0.66] |
| results | +0.01 [−0.19, +0.44] |
| article | −0.78 [−1.29, +0.53] |

The primary passes and so does every guard except gate 4. That one misses on width: its point estimate is −0.16 pp, and its upper bound is +0.71 against a +0.5 pp bar. Without the exclusion the results are the same, with gate 4 at −0.10 [−0.66, +0.57]. The round, as preregistered, does not merge without a ruling.

## Amendment 2 (Captain ruling after the `waj` data, preregistered 2026-12-08 before batch `wak`)

The Captain ruled after seeing `waj` that its other-screens guard is calibrated by the A/A rule CREW.md added the same day. This ruling was made after the data, and it is labelled that way here.

- **A/A batch `wak`:** two arms, `x0` and `x1`, both on control build 272ce05c (`dev/session-replay` 34aca253). Seed 51602, 14 runs per arm, interleaved, `--workers 2`. Scored with the same renderer (`v1ai`, same store) and the same host-speed exclusion (more than 1.5 × the batch median main-thread ms per walk).
- **Statistic:** the same other-screens statistic as gate 4. It is the per-run mean pixel diff over motion samples labelled welcome, languages, explore, topics, search, results or article, as the median difference `x1` − `x0` with a 95 % bootstrap CI, seed 49101.
- **Verdict:**
  - If the A/A CI upper bound is above +0.5 pp, gate 4 can't be resolved at this n. It becomes reported only, and `waj` merges under CREW.md.
  - If it is at most +0.5 pp, gate 4 stands and `waj` fails. The welcome screen's +1.15 pp shift then gets investigated.

## Result of amendment 2 (A/A batch `wak`, seed 51602, 14 runs per arm, Captain ruling after the data)

The host-speed rule excluded `wak07` (`x0`, 8.43 ms per walk, cut 8.38). That leaves 13 `x0` runs and 14 `x1` runs.

| A/A statistic | Result |
|---|---|
| **Other screens' pixel diff (gate 4's statistic)** | **−0.07 pp [−0.53, +0.32]** |
| Settled privacy-screen pixel diff | +0.04 pp [−0.03, +0.11] |
| Lag p50 | −6.25 ms [−52.0, +59.3] |

A/A per screen:

| Screen | Effect |
|---|---|
| welcome | +0.43 [−0.69, +1.94] |
| languages | −0.01 [−0.06, +0.05] |
| explore | +0.46 [−0.90, +0.89] |
| topics | +0.06 [−0.05, +0.10] |
| search | −0.26 [−0.95, +0.38] |
| results | −0.12 [−0.50, +0.27] |
| article | +0.41 [−0.82, +1.05] |

The A/A upper bound, +0.32 pp, is within the +0.5 pp bar. Gate 4 therefore stands, and **`waj` fails**. Nothing merges.

Why welcome moved +1.15 pp in `waj`: the SDK sent the same welcome records in both arms. No `ai` appears before the first tap. The median per arm was 6 records and 1,918 bytes before the tap, over 21 walks. Every run in both arms has a per-run median welcome pixel diff of 4.81 to 4.84 %. The arm means differ only through a handful of spike samples during launch and the transition. Welcome's own A/A interval reaches +1.94 pp, which covers +1.15. The welcome shift is noise on that screen, not an effect of the change. The pooled other-screens guard is tighter than welcome alone, so it can still fail on such noise at n = 14.

## Amendment 3, confirmatory round (Captain ruling, preregistered 2026-12-08 before batch `wal`)

`waj` stays a failure. This is one new confirmatory round with more runs. Every statistic and every guard is exactly as in amendments 1 and 2.

- **Base:** the SDK branch merges `dev/session-replay` 96072e22 (ce8cf458). Both arms are rebuilt on that base:
  - `b0` is 96072e22, Wikipedia build job 4537cc54.
  - `b1` is ce8cf458, build job f0cc24cd.
- **Batch `wal`:** seed 51603, **24 runs per arm**, interleaved, `--workers 2`. Scored with renderer `v1ai`, against a store rebuilt from `b1`'s artifact.
- **Host-speed exclusion:** unchanged. A run whose mean main-thread milliseconds per walk exceeds 1.5 × the batch median is excluded from every gate. The round fails if an arm keeps fewer than 10 runs.
- **Primary:** unchanged. Mean per-run pixel diff over privacy-labelled motion samples from 1 s after the run's first privacy sample. The median difference `b1` − `b0` must have a 95 % bootstrap CI upper bound below 0 (seed 49101).
- **Gate 4, other screens:** unchanged, CI upper bound ≤ +0.5 pp. It covers welcome, languages, explore, topics, search, results and article, with no screen or sample dropped.
- **Gates 2, 3, 5 and 6:** unchanged.
  - Bytes/min ≤ +5 %.
  - Same-Mac benchmark: no rise above 10 % with a CI excluding 1, rerun on the new base.
  - Lag p50 upper bound < +100 ms.
  - Title loss at Fisher one-sided α = 0.1.
- **If the round passes,** g merges under CREW.md. **If it fails,** g is parked and the Captain takes it to Billy.

## Result of amendment 3 (batch `wal`, seed 51603, 24 runs per arm)

All 48 runs completed; one `b1` run, `wal47`, failed at device start and its retry, `wal47r`, is the run that counts. The host-speed rule excluded four runs, cut 8.69 ms per walk:

| Run | Arm | ms per walk |
|---|---|---|
| `wal06` | `b0` | 9.53 |
| `wal23` | `b0` | 13.02 |
| `wal24` | `b0` | 9.44 |
| `wal44` | `b1` | 11.03 |

That leaves 21 `b0` runs and 23 `b1` runs.

| Gate | Result | Rule | Verdict |
|---|---|---|---|
| 1. Settled privacy-screen pixel diff | 4.08 → 2.95 %, **−1.13 pp [−1.20, −0.91]** | upper < 0 | pass |
| 2. Bytes/min | ×1.036 | ≤ +5 % | pass |
| 3. Benchmark, 96072e22 → ce8cf458, 10 interleaved runs each | mean ×0.963 [0.863, 1.074], p95 ×0.954 | not > +10 % with CI excluding 1 | pass |
| 4. Other screens' pixel diff | −0.03 pp [−0.46, **+0.47**] | upper ≤ +0.5 pp | pass |
| 5. Lag p50 | +6.0 ms [−71.5, +80.0] | upper < +100 ms | pass |
| 6. Title loss | 1/23 against 0/21, Fisher one-sided p = 0.52 | p ≥ 0.1 | pass |

Reported only. Per-screen effects, from all scored runs:

| Screen | Effect |
|---|---|
| welcome | +0.01 [−1.30, +2.26] |
| languages | −0.68 [−0.73, −0.61] |
| explore | +0.11 [−0.59, +0.82] |
| topics | −0.27 [−0.33, −0.21] |
| search | +0.15 [−0.30, +0.64] |
| results | −0.05 [−0.33, +0.20] |
| article | +0.26 [−0.47, +0.91] |

The whole privacy screen moves −0.00 pp [−3.23, +3.65]. Title shown (`b_ms` p50): 390 → 397 ms.

The round passes, and g merges under CREW.md.
