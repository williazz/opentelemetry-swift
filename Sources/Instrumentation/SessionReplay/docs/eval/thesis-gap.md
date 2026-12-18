# Thesis: closing the gap between recording and replay

Written 2026-12-06 before the first measured run of the gap experiment, and committed with the
harness it uses. It adds to [thesis.md](thesis.md) and [thesis-swiftui-text.md](thesis-swiftui-text.md),
which stay unchanged. Nothing here changes after the first measured run. The design Billy approved
is `gap-experiment.md` in the Captain's drive (`handoffs/REVL-47768/`); this file records where
the runs depart from it and why.

Probe runs shaped the expectations below and are excluded from every result. They are `c0p1`,
`c1p1`, `c1p2`, `c1-noanim`, `c1-noscroll` and `c1-nochange` on HackerNewsDemo, plus two
pilot probes per app, all marked `"measured": 0`.

## Question

Across five iOS app architectures, how much of the gap between replay and Revyl's recording of the
same run does each change close: capture (C1 against C0), viewer tweening (V1 against V0), and
both? What does C1 cost on the device?

## Arms

| Arm | Build | Launch settings |
| --- | --- | --- |
| `c0` | SDK at [`aba1ea75`](https://github.com/williazz/opentelemetry-swift/commit/aba1ea75c04b3b3cfb73c526428c09ca7996d483) | replay on |
| `c1` | SDK at [`9eeb49b7`](https://github.com/williazz/opentelemetry-swift/commit/9eeb49b7d343d621e5e29ae7ab370e3b44391ed1), all C1 parts on (the default) | replay on |
| `off` | the `c1` build | `SESSION_REPLAY=off` |

Every arm records touches and sends text and images unmasked, as earlier studies did. Each run is
scored offline by three viewers on the same logs:

- `step`: `replay-player.js` showing each record as it lands (V0 for C0).
- `compose`: `composeAt`, which also plays `an` and `ss` (V0 for C1). On a C0 run it equals `step`.
- `v1`: REVL-47966's `renderAt` at [`db860811`](https://github.com/williazz/opentelemetry-swift/commit/db860811) on `dev/session-replay-viewer` (V1).

HackerNewsDemo also runs a leave-one-out ablation on the `c1` build:

| Arm | Launch settings |
| --- | --- |
| `c1-nochange` | `SESSION_REPLAY_ON_CHANGE=off` |
| `c1-noanim` | `SESSION_REPLAY_ANIMATIONS=off` |
| `c1-noscroll` | `SESSION_REPLAY_SCROLL=off` |
| `c1-fast` | `SESSION_REPLAY_MIN_INTERVAL=0.0333` (walks up to 30 per second) |

## Apps

Each app is built on Revyl's cloud runners from the pin, patch and profile in
`Examples/SessionReplayPlayer/eval/apps/<app>/`, once with each SDK revision. It is driven
logged out by `drive/run.py` with the scenario file beside it.

| Architecture | App and pin | Scenario |
| --- | --- | --- |
| UIKit | Wikipedia iOS `releases/2026.12.02` (18391d6f) | `wikipedia-v1` |
| SwiftUI-first | Ice Cubes v2.1.7 (98098b9c) | `icecubes-v1` |
| Mixed UIKit and SwiftUI | HackerNewsDemo, in this repository | `tour-v1` |
| React Native, New Architecture | Ignite demo from ignite-cli 11.5.0 (a0464bf1), React Native 0.83 with Fabric | `ignite-v1` |
| Flutter | Wonderous (30ccc36a) | `wonderous-v1` |

## Departures from the design

- **Ignite replaces Bluesky.** On iOS, Bluesky shows only its sign-in and sign-up screens to a
  logged-out user: `src/view/shell/createNativeStackNavigatorWithAuth.tsx` (L124–126 at 2d795887)
  renders `<LoggedOut />` for every route when `!hasSession && IS_NATIVE`. The design names Ignite
  as the alternate. The Bluesky integration stays in `eval/apps/bluesky/`, unused.
- **Off uses the C1 build** with replay switched off, so Off measures the C1 binary's fixed cost.
- **Hitches are not measured.** Revyl's perf stream carries app CPU and memory, not frame times.
- **Walk p99 is a bound.** Records carry cumulative walk counters, not single walks, so
  `gap_cost.py` reports the p99 of the mean walk time per record interval. That is at most the
  true p99. Walk counters exclude C1's display-link scroll sampling, which app CPU includes.
- **Motion-window wire** is replay body bytes per minute of motion (`gap_cost.py`), not gzip wire
  bytes, because requests batch several records.

## Schedule and size

Each app runs one batch with `drive/batch.py`: `c0`, `c1` and `off` × 10, interleaved in a seeded
shuffle, two runs at a time. HackerNewsDemo's batch also holds the four ablation arms × 10, so it has
70 runs. The other apps have 30 each, for 190 measured runs. The seeds are 47801 (Wikipedia),
47802 (Ice Cubes), 47803 (HackerNewsDemo), 47804 (Ignite) and 47805 (Wonderous). The five batches
run at the same time from separate hosts, so device-pool drift falls across apps and arms alike.

## Metrics and statistics

- **Primary:** edge SSIM in motion windows (`motion_score.py`, 30 fps; a sample is in motion when
  the recording changed in the last 100 ms).
- **Fidelity:** edge SSIM in still windows; text recall and precision, box recall at IoU 0.5 and
  screen agreement (`score_run.py`); replay changes per second in motion; text shift in points.
- **Cost:** main-thread share and ms per walk, logs on the wire, app CPU p50 (`score_run.py`);
  walk p99 bound, motion and still body KB/min, resident memory (`gap_cost.py`).

Per app and arm: p50 with the order-statistic 95 % CI, from n ≥ 6. The capture effect is the
difference of medians, `c1` (compose) minus `c0` (step), with a 95 % bootstrap CI (10 000
resamples, seed 47800). The viewer effect is the median of paired per-run differences, `v1` minus
`compose` (or `step` on C0), with the order-statistic CI. No means, no p-values, no outlier removal.
A run fails on a session or step timeout, on no replay record, or on fewer than 3 matched touches.
A failed run is retried once under a new id, and both attempts stay in `batch.jsonl`.

## Decision rule (from the design)

Keep C1 if motion edge SSIM rises, with a CI that excludes 0, on at least three of the five
architectures, and these guardrails hold:

- main-thread share at most 2 %;
- walk p99 bound at most 8 ms;
- app CPU at most +2 points over `c0`;
- motion body bytes at most 1.5× `c0`.

Keep each C1 part only if removing it lowers HackerNewsDemo's motion edge SSIM with a CI that
excludes 0. Adopt the 1/30 s minimum interval only if `c1-fast` beats `c1` that way and keeps the
guardrails. V1 ships if its still-window edge SSIM is not lower than V0's (paired CI upper bound
≥ 0) on every architecture.

## Expected answer

The design predicted that C1 would roughly double motion edge SSIM. The probes say otherwise.
Motion edge SSIM on HackerNewsDemo was 0.877 for c0 (step) and 0.874 for c1 (compose), and still
frames scored 0.949 in both. Most motion pixels are scrolls and pushes whose start and end the
walks already catch. Edge SSIM at 30 fps barely rewards the frames in between. Revised
expectations:

1. **C1 fails the decision rule.** The capture effect on motion edge SSIM is within ±0.02 on every
   architecture, with a CI that includes 0 on at least three. It is largest on the scroll-heavy
   UIKit and SwiftUI feeds (Wikipedia, Ice Cubes): +0.00 to +0.03.
2. **Flutter shows no effect.** Wonderous draws in one Metal layer, so C1 has no layers to watch
   and no animations to declare. Every metric for `c1` equals `c0`'s within ±0.01.
3. **React Native gains nothing from declarations.** Ignite's animations run through React
   Native's animated props or the native stack, not through layer animations the reader
   understands. Few `an` entries arrive (p50 under 10 per run), and the capture effect is within
   ±0.01.
4. **Motion is visible in replay but not in the score.** Replay changes per second in motion rise
   from about 4 (step) to 15–25 (compose and v1) on UIKit, SwiftUI and HackerNewsDemo. Text shift in
   motion falls by under 0.1 pt.
5. **The viewer effect is small and positive.** `v1` minus V0 in motion is +0.000 to +0.015 per
   app, with a CI excluding 0 on HackerNewsDemo. Still-window edge SSIM is unchanged (±0.002), so
   V1 ships.
6. **Architecture dominates.** Text recall p50 is above 0.85 on Wikipedia (article excluded), Ice
   Cubes and HackerNewsDemo; below 0.05 on Ignite and Wonderous.
7. **C1's guardrails hold except the walk tail.** Main-thread share stays under 2 % and app CPU
   within +1 point of `c0`. Motion body bytes rise 1.05×–1.3×. The walk p99 bound exceeds 8 ms on
   at least two apps, Wikipedia (about 6 ms per walk at p50 already) among them, in both `c0` and
   `c1`. C1 raises the bound by 1–4 ms where it declares animations.
8. **Ablation:** no single part's removal lowers motion edge SSIM with a CI excluding 0. `c1-fast`
   raises replay changes per second but not motion edge SSIM, and its main-thread share stays
   under 2 %.
