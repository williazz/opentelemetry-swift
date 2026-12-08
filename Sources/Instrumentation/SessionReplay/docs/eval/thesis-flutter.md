# Thesis: Flutter render-tree capture against the Metal placeholder

Written before the measured runs.

## Question

Flutter draws every screen into one Metal layer, so replay of a Flutter app is one grey
placeholder per frame. Does walking Flutter's element and render tree in Dart, and drawing its
wireframes in place of the placeholder, bring replay of real Flutter apps closer to their
recordings, without breaking time sync or costing the UI isolate (the iOS main thread) more than
the native budget allows?

## Arms

Two public App Store Flutter apps with source, iPhone 18 Pro Max iOS 27.0 simulators on Revyl,
eval defaults (text unmasked, images `content`, touches on). Each app runs one debug simulator
build (Flutter builds the simulator in debug only) with SDK fb93a9aa (dev/session-replay plus
`ReplayEmbeddedContent`) and the `opentelemetry_session_replay` plugin; the arms differ only in
the launch environment:

- **before**: `SESSION_REPLAY_FLUTTER=off`. The Dart side never starts, the plugin never
  registers content, and the native walk draws the Metal placeholder, as dev/session-replay does.
- **after**: Flutter capture on.

Apps and scenarios:

- **Wonderous** (`eval/apps/wonderous`, `scenario-wonderous.json`), Revyl build 60956a9c, plugin
  a8083ebc. Prefix `fw`, seed 49685, 10 runs per arm, interleaved by `drive/batch.py`.
- **LocalSend** (`eval/apps/localsend`, `scenario-localsend.json`), plugin at this branch's head
  when its build is made (recorded in the report). Prefix `fl`, seed 49686, 10 runs per arm.

A third arm per app, **private** (`run.py --arm private`: text masked, images placeholders, the
SDK defaults), 10 runs on Wonderous, is checked only for privacy.

## Metrics

- **Pixel diff (primary):** per run, the mean of `pixel_diff` over every 30 fps sample of
  `motion_score.py --viewer v1` (viewer dev/session-replay-viewer 9df897b5).
- **Time:** per run, `score_run.py`'s screen-transition lag p50 (`lag.stats_s.p50`) and touches
  matched. The before arm has no text, so no screen labels and no lag; lag is an absolute bound on
  the after arm.
- **Cost** (`eval/flutter_cost.py`): `dart_walk_share` and `dart_walk_ms_max` (UI isolate),
  `main_thread_share` (replay records' `st`), `slow_build_share` (frames whose build took over
  16.7 ms) and `raster_p90_ms`, from Flutter's FrameTiming.
- **Privacy:** `privacy_check.py` on each private run: no unmasked text, no image resources.

## Decision rule

Medians over runs with 95 % bootstrap CIs of the difference of medians (10,000 resamples, seed 1).
Flutter capture passes on an app if all hold:

1. Pixel diff, after − before: CI upper bound below 0.
2. After-arm lag p50: median within ±250 ms (one `minimumInterval`), and touches matched no fewer
   than the before arm's median minus 1.
3. `dart_walk_share` at most 0.02 (the budget) in every after run, and median
   `main_thread_share` at most 0.02.
4. Frames, after − before: `slow_build_share` CI upper bound at most +0.02, and `raster_p90_ms`
   CI upper bound at most +1.0 ms.

Privacy passes if every private run passes `privacy_check.py`.

## Expected answer

Both apps pass. Wonderous' pixel diff falls by at least 10 pp, from about 70 % (a light grey box
over a mostly dark, illustrated app) as backgrounds, text and read-back illustrations appear.
LocalSend's falls by less, 3 to 10 pp, because its light Material UI is already close to the grey
placeholder. Walks average 1 to 3 ms with a maximum under 16 ms in debug builds, a UI-isolate share
under 1 %. Build p90 rises by under 0.5 ms because walks run in post-frame callbacks; raster is
unchanged because walks never touch the raster thread, though image read-back adds small raster
work. Debug JIT costs are upper bounds on release costs.

## Amendment 1 (2026-12-08, before any measured run)

The before arm's switch never reached Dart. `ReplayEval.start` read `SESSION_REPLAY_FLUTTER` from
`Platform.environment`, but Revyl's `--launch-env` reaches the app where native code reads it
(`Telemetry.setting`: environment, then `UserDefaults`), not Dart's process environment. Probe
`fp02off` still captured Flutter content. The first Wonderous batch was stopped after four runs
had started and its data discarded.

`ReplayEval.start` now asks native for each setting over the `otel.eval` channel (`setting`
method), so both arms read the same source the SDK does. Measured builds: Wonderous
`a602020b-39db-4721-bb3e-21ce82914ac1`; LocalSend is named in its README once built. The metrics,
decision rule and expected answer are unchanged.

LocalSend's scenario (`eval/apps/localsend/scenario-localsend.json`) visits Receive, its device
info popover, History, Send, Settings (toggling Quick Save on and off) and scrolls Settings to the
About block. No message is typed and no file is sent: both need a second device.

The native scheduler's budget charges only the UIKit walk's own duration. The Dart walk's time
reaches `st[1]` through `additionalMainThreadMicros` but never slows native walks; the Dart side
keeps its own 100 ms timer.

## Amendment 2 (2026-12-08, before the runs it governs)

Result of the first pass: LocalSend passes every rule. Wonderous passes rules 1 and 3 but fails
rule 2 (after-arm OCR lag p50 274 ms) and rule 4 (`raster_p90_ms` difference CI upper +1.38 ms,
medians equal). The OCR lag waits for screen anchors that the viewer's re-wrapped system font
breaks. The raster CI is wide because of simulator outliers in both arms. On the Captain's ruling,
Flutter merges onto dev/session-replay once all three of these hold:

1. **Font-independent lag.** `eval/transition_lag.py`: for each touch that both the recording and
   the replay saw, over the 2.5 s after it, the shift in whole 30 fps samples from −1.0 to +1.5 s
   that minimises the mean absolute RGB difference between the replay at t and the recording at
   t − shift. The frames are downscaled to a fifth of their point size, below the status bar.
   A touch counts only if the recording changed in at least 3 samples of its window. A shift at
   the search bound counts at the bound. Per run, the p50 over counted touches. Rule: the
   after-arm median of per-run p50s lies within ±250 ms, both on the 10 after runs above and on the
   20 after runs below. OCR lag stays a secondary. The method was developed on one run, fw09
   (p50 133 ms), before this amendment; no other run had been measured with it.
2. **Raster at n = 20.** New batch, prefix `fr`, seed 49687, before and after only, 20 runs each.
   Wonderous Revyl build `86dc142e-db92-4583-9e29-7cda7f81ed19` (SDK b30dd070, which merges
   dev/session-replay 750fb13b; plugin 62fba9f4). The statistic is unchanged, and its medians and
   median-difference CIs are the outlier handling: no run is excluded for its values. A run that
   fails (non-zero exit, or `score_run.py` status other than ok) is replaced to reach 20. Rules 1,
   3 and 4 apply to this batch as written. Rule 4's `raster_p90_ms` CI upper must be at most
   +1.0 ms.
3. **Native guard on Wikipedia.** b30dd070 changes `UIKitCaptureSource`, which every UIKit app
   uses. Wikipedia `wikipedia-v1`, n = 10 per arm, prefix `wkf`, seed 49688. Arm `base` is SDK
   750fb13b (build `1bce56ad-cc36-4cb2-a359-a274f0c57caa`). Arm `flutter` is SDK b30dd070 (build
   `b9213275-abfb-4c09-90e5-3bfdd51269c0`). The guard passes if the session pixel diff (the mean
   over motion-v1 samples) difference CI upper is at most +0.5 pp, and the OCR lag p50 difference
   CI upper is at most +100 ms. Transition lag is reported too.

## Result

First pass (Amendment 1), n = 10 per arm:
- **LocalSend passes every rule.** Pixel diff −3.0 pp [−3.6, −2.3], lag p50 147 ms, walk share
  ≤ 0.004, `raster_p90_ms` Δ CI upper +0.05 ms.
- **Wonderous fails rules 2 and 4.** Pixel diff −62.9 pp [−64.2, −62.3]; OCR lag 274 ms;
  `raster_p90_ms` Δ CI upper +1.38 ms.
- **Privacy passes** on all 20 private runs.

Amendment 2:

| Check | Result | Rule | Verdict |
|---|---|---|---|
| Transition lag, after-arm median of run p50s, `fw` (n = 10) | 150 ms (133–233) | ±250 ms | passes |
| Transition lag, after-arm median of run p50s, `fr` (n = 20) | 150 ms (100–167) | ±250 ms | passes |
| `fr` pixel diff, after − before | −63.4 pp [−63.9, −62.9] | CI upper < 0 | passes |
| `fr` OCR lag p50, after arm (secondary) | 200 ms | — | — |
| `fr` `dart_walk_share` max / median `main_thread_share` | 0.0068 / 0.0053 | ≤ 0.02 | passes |
| `fr` `slow_build_share` Δ | −0.0013 [−0.0029, +0.0012] | CI upper ≤ +0.02 | passes |
| `fr` `raster_p90_ms` Δ | +0.17 ms [−0.25, +0.57] | CI upper ≤ +1.0 ms | passes |
| `wkf` session pixel diff, flutter − base | −0.08 pp [−1.07, +0.49] | CI upper ≤ +0.5 pp | passes |
| `wkf` OCR lag p50, flutter − base | +65 ms [−44, +99] | CI upper ≤ +100 ms | passes |
| `wkf` transition lag p50, flutter − base | −17 ms [−50, +25] | reported | — |

Both Wikipedia guards pass with little room: +0.49 pp against +0.5 pp, and +99 ms against
+100 ms. The font-independent lag on the same runs shows no regression. `fr22` failed to start a
device and was replaced by `fr22r`. Flutter capture merges onto dev/session-replay on the
Captain's ruling.
