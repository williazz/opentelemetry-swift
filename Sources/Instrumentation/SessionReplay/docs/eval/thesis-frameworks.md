# Thesis: which other iOS UI frameworks session replay sees

Written before any measured run.

## Question

Session replay walks UIKit views. Which cross-platform UI frameworks, other than React Native,
Flutter and web views (owned elsewhere), does it already replay, which does it replay in part, and
which draw where the walk can't see?

## Arms

One app per framework: a published App Store app with public source where one builds, else the
framework's official sample. SDK 6d1f1fa0 (dev/session-replay 750fb13b plus the env-gated trace,
off). iPhone 18 Pro Max simulators on Revyl, eval defaults (text unmasked, images `content`,
touches on), at least 3 runs per app of one scripted tour of 60 to 95 s.

- Compose Multiplatform (Skia on Metal)
- .NET MAUI (UIKit handlers); Xamarin by mechanism, since it no longer builds with a current Xcode
- NativeScript (UIKit views from JavaScript)
- Kotlin Multiplatform with native UI (SwiftUI or UIKit)
- Unity UI (uGUI or UI Toolkit, Metal)
- Cordova, on `dev/session-replay-webview` 1767ed55 with `capturesWebViews: true`, as a check of
  REVL-49683's capture on a second web-view host

Expo (REVL-49684's Ignite) and Capacitor and Ionic (REVL-49683's Voyager) are counted from those
threads.

## Metrics

Per run, from `eval/score_run.py` with the app's screen anchors and `eval/motion_score.py
--viewer v1`:

- **Text recall** (still frames) and **screen agreement**, the classification metrics.
- **Pixel diff** (motion and still), reported beside them: a blank or grey replay scores well
  against a light screen, so it does not classify.
- Guards, reported: walk gaps (`trace_holes.py` with `SESSION_REPLAY_TRACE=on` on a fourth run),
  main-thread share (`st`), lag p50.

## Decision rule

Medians over each app's runs:

- **works**: text recall at least 0.80 and screen agreement at least 0.80, the range of the
  native UIKit and SwiftUI App Store apps (Swiftfin 0.95/0.86, VLC 0.97/0.89, Pocket Casts
  0.86/0.96).
- **blind**: text recall at most 0.20 and screen agreement at most 0.20.
- **partial**: anything else.

An app with fewer than 5 OCR words per still frame (a game) is classified by the share of video
samples whose replay draws only a placeholder over the framework's surface: at least 0.8 is
blind, at most 0.2 works, else partial.

A framework classed partial or blind gets a capture of its own, with its own thesis written before
its measured runs, at n of at least 10 per arm.

## Expected answer

- Compose Multiplatform: blind. Skiko draws into one Metal layer, as Flutter does.
- MAUI and Xamarin: works. Handlers create UIKit views (UILabel, UIButton, UITableView).
- NativeScript: works. Its views are UIKit views created from JavaScript.
- Kotlin Multiplatform with native UI: works. The UI is SwiftUI or UIKit.
- Unity: blind. UnityView is one Metal layer, and uGUI makes no views.
- Cordova: works on the web-view branch, blind (one placeholder) without it.
