# Thesis: Compose Multiplatform layout-tree capture against the blank Compose view

Written before the measured runs.

## Question

Compose Multiplatform 1.13 draws every screen of an iOS app into one `CMPMetalLayer`, a plain
`CALayer` subclass that presents IOSurface drawables, so the UIKit walk sees no text, no shapes and
not even the Metal placeholder: replay of a Compose app is the window's white background with
nothing on it (KotlinConf baseline, text recall 0, screen agreement 0). Does walking Compose's
layout tree in Kotlin, encoding it as ReplayCodec v1 and drawing it as `ReplayEmbeddedContent` in
place of the Compose view bring replay of a real Compose app closer to its recording, without
breaking time sync or costing the main thread more than the native budget allows?

## Arms

The official KotlinConf app (JetBrains/kotlinconf-app 2e543d69, `eval/apps/kotlinconf`,
`scenario-kotlinconf.json` `kotlinconf-v2`, which adds the Golden Kodee gradient page and the dark
theme to the baseline's `kotlinconf-v1`), iPhone 18 Pro Max iOS 27.0 simulators on Revyl, eval defaults (text
unmasked, images `content`, touches on), `SESSION_REPLAY_TRACE=on` in every run so frame drops are
counted. One Release simulator build, made by `apply.sh <dir> <sdk> --compose` with the SDK and the
Kotlin library at this branch's head when the build is made (`dev/session-replay-compose`:
dev/session-replay-flutter b7019c7c with `ReplayEmbeddedContent`, plus the eval trace pin
6d1f1fa0, plus `compose/opentelemetry-session-replay` and the `SessionReplayCompose` bridge); its
Revyl build id and SDK revision are recorded in `eval/apps/kotlinconf/README.md` before the first
measured run. The arms differ only in the launch environment:

- **before**: `SESSION_REPLAY_COMPOSE=off`. `main.ios.kt` reads it as `ReplayTelemetry.setting`
  does, from the process environment, then from launch-argument `UserDefaults` (where Revyl's
  `--launch-env` reaches the app, per Flutter's Amendment 1), so `SessionReplayCapture` composes the
  app unchanged and never walks, and the native walk sees the bare Compose view, as on
  dev/session-replay.
- **after**: Compose capture on.

Prefix `kc`, seed 49751, 10 runs per arm interleaved by `drive/batch.py`, 2 workers.

A third arm, **private** (`run.py --arm private`: text masked, images placeholders, the SDK
defaults, capture on), 5 runs, is checked only for privacy.

## Metrics

- **Pixel diff (primary):** per run, the mean of `pixel_diff` over every 30 fps sample of
  `motion_score.py --viewer v1` (viewer dev/session-replay-viewer 2f430817), `motion-v1.csv`.
- **Pages the baseline misses most:** the same mean over the Golden Kodee phase (from the Golden
  Kodee tap to the info tab tap) and over the dark phase (from the dark theme tap to the end of the
  recording), from each step's `t_epoch_ms` in `run.json` and `app_ms` in `motion-v1.csv`.
  Reported beside the primary, not part of the decision rule.
- **Beside it:** `score_run.py`'s median text recall and screen agreement per run with
  `screens-kotlinconf.json`, which classify the after arm by `thesis-frameworks.md` (works, partial,
  blind); and `pixel_diff_motion` and `pixel_diff_still`.
- **Time:** per run, `score_run.py`'s screen-transition lag p50 (`lag.stats_s.p50`) and touches
  matched. The before arm has no text, so no screen labels and no lag; lag is an absolute bound on
  the after arm.
- **Cost** (`eval/apps/kotlinconf/compose_cost.py`): `kotlin_walk_share` (Kotlin walks over wall time, from the
  app's `eval.compose.walks` records), `main_thread_share` (replay records' `st[1]`, native walks
  plus Kotlin walks plus native decoding, over the record span) and `dropped_share` (the trace's
  `dr / (fr + dr)` display-link frames, from the last trace record).
- **Privacy:** `privacy_check.py --scenario eval/apps/kotlinconf/privacy-kotlinconf.json` on each
  private run: none of 13 on-screen strings sent, touches recorded on every tap the app sees; and
  no `session.replay.resource` record (images are placeholders).

## Decision rule

Medians over runs with 95 % bootstrap CIs of the difference of medians (10,000 resamples, seed 1).
Compose capture passes if all hold:

1. Pixel diff, after − before: CI upper bound below 0.
2. After-arm lag p50: median within ±250 ms (one `minimumInterval`), and after-arm touches matched
   no fewer than the before arm's median minus 1.
3. `kotlin_walk_share` at most 0.02 in every after run, and median after-arm `main_thread_share` at
   most 0.02.
4. Frame drops, after − before: `dropped_share` CI upper bound at most +0.01.

Privacy passes if every private run passes `privacy_check.py`.

## Expected answer

Passes. Two unmeasured probes on build c8b42aa1 (SDK 1500a9af) set these expectations: kq01on
(capture on) and kq02off (`SESSION_REPLAY_COMPOSE=off`, one wireframe per record, which shows the
switch reaches the app). Their side-by-sides showed two walker defects, fixed before the measured
build. Wrapped labels were drawn on two lines at an 8 pt inset, which pushed most text out of its
frame (3d7b9116). Cards clipped by `Modifier.clip` lost their rounded corners (079d3a95). Probe kq301 on the measured
build 5757494d (`kotlinconf-v1`) confirmed both fixes: text recall 0.95, screen agreement 0.97, lag
p50 77 ms over 10 transitions, 13 of 15 touches matched.

The baseline replay is a white page over a mostly white UI, so on `kotlinconf-v1` its pixel diff is
already low: about 0.15 per-run mean (kb01 0.155, kb02 0.154). Capture adds the grey cards, the tab
bar, text and vector icons, yet kq301 measured 0.136, so on those mostly white screens the gain
is small. `kotlinconf-v2` adds about 15 s
of Golden Kodee and dark pages that the blank replay misses almost entirely, so the before arm
should sit near 0.25 and the after arm at 0.13 to 0.17, a fall of 8 to 12 pp. Text recall and
screen agreement rise from 0 to at least 0.6, so the after arm classifies as works or partial.

The Golden Kodee page and the dark theme are where the blank replay misses most: REVL-49673's
KotlinConf baseline (SDK c614f6f2, build 561a8f79, n=3) put their worst frames at 0.95 and 0.94.
Capture draws the dark backgrounds, cards and light text of the dark theme, so the dark phase
should fall below 0.3. The Golden Kodee gradient draws as one shape in the mean of its stops, and
the rays and the Kodee logo draw only as far as they are painters; expect 0.3 to 0.5 there.

Coil `AsyncImage` content stays missing: Info's KotlinConf logo and the speaker photos. Its painter
lives in a Coil-internal modifier node the walker cannot read without depending on Coil.

kq01on's walks took 0.5 ms mean and 1.6 ms max in the Release Kotlin/Native build:
`kotlin_walk_share` 0.0007 and `main_thread_share` 0.0017. Its trace dropped 0.23 % of frames,
against 0.19 % for kq02off. Expect `kotlin_walk_share` under 0.002, `main_thread_share` under 0.005,
and a `dropped_share` difference under 0.2 pp.

## Amendment 1

Written after the measured batch started and before any private run was scored. The privacy metric
names its expectations file, `privacy-kotlinconf.json` on dev/session-replay-eval-kotlinconf-compose,
which lists on-screen strings a masked run must not send. Probe kq301 (unmasked) sends 10 of them,
which shows the check sees them; the other three are on `kotlinconf-v2`'s new pages.

## Amendment 2

Written after the measured runs. They ran on build 5757494d, whose SDK is 079d3a95: the Compose
capture on dev/session-replay-flutter b7019c7c plus the eval trace pin 6d1f1fa0. The branch then
merged dev/session-replay a93f8c57 (9179965b), which carries Flutter capture with the same
`ReplayEmbeddedContent` and an identical `FlutterReplayDecoder.swift`; no measured run used that
base.

## Result

Passes, n=10 per arm and 5 private (`kc01` to `kc25`, seed 49751).

| Metric | before | after | after − before, 95 % CI |
| --- | --- | --- | --- |
| Pixel diff, per-run mean (primary) | 0.249 | 0.130 | −0.120 [−0.121, −0.116] |
| Golden Kodee phase | 0.897 | 0.149 | −0.748 [−0.767, −0.679] |
| Dark phase | 0.795 | 0.094 | −0.700 [−0.776, −0.682] |
| Pixel diff in motion / still | 0.149 / 0.130 | 0.144 / 0.046 | −0.005 / −0.085 |
| Text recall / screen agreement | 0 / 0 | 0.968 / 0.968 | |
| Lag p50 | | 81 ms | |
| Touches matched (of 20) | 18.5 | 19 | +0.5 [−1, +2] |
| `kotlin_walk_share` (max over runs) | | 0.0008 (0.00097) | |
| `main_thread_share` | 0.00067 | 0.00179 | +0.0011 |
| `dropped_share` | 0.0019 | 0.0022 | +0.0003 [−0.0010, +0.0013] |

All five private runs pass `privacy_check.py` and send no `session.replay.resource` record. The
after arm classifies as works (median text recall and screen agreement both at least 0.80). The fall
beat the expected 8 to 12 pp only slightly; the Golden Kodee phase fell far more than expected (to
0.15, not 0.3 to 0.5), because its purple background and rays are painters the walker draws. Coil
`AsyncImage` content (Info's logo, speaker photos, Golden Kodee avatars) stays missing, as expected.
