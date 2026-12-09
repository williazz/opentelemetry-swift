# Medito

**`eval/apps/medito`**, part of the replay-fidelity eval, pins Medito, a free meditation app
([meditohq/medito-app](https://github.com/meditohq/medito-app), AGPL-3.0,
[App Store](https://apps.apple.com/us/app/medito-mindfulness-meditation/id1500780518)), and adds the
`SessionReplay` SDK to its native Runner and the fork's Flutter plugin to the app, so `drive/run.py` and `score_run.py` can score replay on a
Flutter app with audio playback and image-heavy packs. It runs in the app's own **mock mode**, so its
content is placeholder data, not Medito's (see Content).

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[medito-app checkout + sdk.patch + build.patch]:::b
  C -->|revyl build, revyl.yaml| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-medito.json| R[run dir]:::y
  R -->|score_run.py --screens screens-medito.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, release tag (`2612.5.0`, the newest tag at pin time) and commit, the
    architecture, the App Store link, the license, the content source, the Flutter version, and the
    default SDK revision, which must contain `flutter/opentelemetry_session_replay` (7320da63 or
    later).
- `sdk.patch`
  - : `git diff` against the pinned commit: adds `ios/Runner/Telemetry.swift`, calls
    `Telemetry.start()` from `AppDelegate`'s `willFinishLaunchingWithOptions`, and adds
    `williazz/opentelemetry-swift` to `ios/Runner.xcodeproj` pinned by revision, with products
    `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions` and
    `SessionReplay`. `Telemetry.swift` is Wonderous's: it reads `OTEL_EXPORTER_OTLP_ENDPOINT`,
    `OTEL_SERVICE_NAME`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES`
    and `SESSION_REPLAY_TOUCHES` from the environment, then launch-argument `UserDefaults`.
- `build.patch`
  - : What a build without Medito's secrets needs. It turns off Firebase and Facebook auto-collection in
    `Info.plist`. It drops the Apple Watch companion from the Runner build (its embed phase, its
    target dependency and `INFOPLIST_KEY_WKCompanionAppBundleIdentifier`), because with a companion
    Flutter refuses a simulator build without a booted-simulator id (`-d`), which the build runners
    lack.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Fetches the pinned commit into `<app-dir>`, resets it, applies both patches, sets the SDK
    revision (default `pin.json`'s), deletes `ios/Flutter/Dart-Defines.xcconfig`, copies
    `revylignore` to `.revylignore` and writes a placeholder `ios/ReplayEval/GoogleService-Info.plist`
    (the app calls `FirebaseApp.configure()` natively and the real file is a CI secret), which setup
    copies to `ios/Runner/`. It then adds the Flutter plugin at the same SDK revision with
    `../flutter_replay_plugin.py`, started after `runApp` in `lib/main.dart`. Rerunning it is safe;
    it keeps `.revyl/`.
- `../flutter_replay_plugin.py <package-dir> <sdk-revision> <dart-file>...`
  - : Shared with the other Flutter apps. Vendors the fork's `flutter/opentelemetry_session_replay`
    plugin at `<sdk-revision>` into `<package-dir>/third_party/`, rewrites its `Package.swift`
    `opentelemetry-swift` revision to the same commit (the app's own package reference names it too,
    or SwiftPM resolves two revisions of one package and fails), adds it to `pubspec.yaml` as a
    `path:` dependency, and calls `SessionReplay.start()` after each `runApp(...)` in the given files.
- `revylignore`
  - : Store art, docs, Android, widgetbook, fastlane and Maestro flows, left out of the source upload.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-medito.json`, `screens-medito.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Content

Medito's backend URL and API key come from compile-time `--dart-define`s that only the team's CI
secret (`PROD_ENV`) holds, and its anonymous-user flow goes through that same backend, so the
public source cannot show real content. The app ships a **mock mode** for contributors
(`lib/mock/`, `.mock.json`, `--dart-define=MOCK_MODE=true`): it skips Firebase, Stripe and Meta,
fakes auth with a static token, and serves three packs and a few tracks from `lib/mock/mock_data.dart`,
with `picsum.photos` cover images (stable per seed) and a 15 s sample MP3 from `samplelib.com`.
The Flutter UI, navigation, onboarding, player and audio are the real app's. The build also sets
`SMOKE_TEST_MODE=true`, the app's own switch for its simulator smoke tests, which pins the onboarding
donation experiments; without it the native-pay arm is a coin flip per install and runs diverge.
`apply.sh` deletes the upstream `ios/Flutter/Dart-Defines.xcconfig`, which no build configuration
references but which carries backend defines; no build here uses any real key.

## Build

```bash
eval/apps/medito/apply.sh ~/.capy/work/apps/medito
revyl app create --name otel-replay-medito --platform ios --json
# copy revyl.yaml to ~/.capy/work/apps/medito/.revyl/config.yaml; fill in project.id
# (any UUID) and app_id
revyl -C ~/.capy/work/apps/medito build --build-profile replay --platform ios --json
```

Revyl's image ships an older Flutter (3.47) in `~/flutter`, and the pinned commit needs Dart 3.14,
so setup clones Flutter 3.50.0 (`.fvmrc`) into `~/flutter-3.50.0` and caches it. Setup then runs
`flutter pub get`, the pigeon generators and `build_runner`, whose outputs are gitignored, and copies
the placeholder Firebase plist. The build is `flutter build ios --debug --simulator
--dart-define-from-file=.mock.json --dart-define=SMOKE_TEST_MODE=true`, ad hoc signed through
`FLUTTER_XCODE_CODE_SIGN_IDENTITY=-`, on `ios-macos-26-xcode-27.1`; the app has a scene delegate.
The working build took four attempts: the image's Flutter, the Watch companion, then the coin-flip
experiment. A cold build takes about 16 minutes and a cached one 6 (build version
`1a594d97-eec7-4531-97bb-dcc0e1718ecc`, Revyl app `otel-replay-medito`).

## Scenario

`medito-v1`, 25 steps over about 95 s on an iPhone 18 Pro Max (440 × 956 pt): a 12 s launch wait,
then 23 taps and swipes and one typed query, on a fresh install with no account.

1. Onboarding: Get started, answer the experience question (its three options are shuffled per
   install; any answer continues), See how to help (mock mode skips the donation page), Skip
   reminders, Continue, and Ask App Not to Track in the system tracking alert.
2. Settings: Sync with Apple Health, scroll Apple's HealthKit sheet, Don't Allow, OK; scroll
   Settings. Declining here first matters: the player otherwise opens the HealthKit sheet 4–7 s after
   Play, with variable delay, and the scripted taps miss it.
3. Home: scroll, open the Beginner's Guide pack, open Introduction to Meditation, Play, let it play
   6 s (animated progress bar over the blurred cover), Pause, close the player, back twice.
4. Explore tab, then Search: type `sleep`.

All 24 actions landed in the probe and all three measured runs (checked from recording frames).

## Known gaps

The Flutter plugin draws Medito's widgets (text, shapes, icons, image boxes) in place of the Flutter
view's Metal layer; a scratch run on SDK 7320da63 (traced, build `0b2158a1`) replays the home,
pack, player, explore and search text. The rest of this section is from before the plugin.

From three runs of `medito-v1` (seed 49673) on SDK `c614f6f2` with the V1 viewer `9df897b5`:

- Flutter draws every screen into one `CAMetalLayer`, so each replay snapshot is a single
  full-screen `metal` placeholder and the screen is always `FlutterViewController`. Nothing of the UI
  appears: V1 pixel diff is 0.90 in motion and still, text recall 0, screen agreement 0, and lag has
  no events. The player's progress bar and play/pause animation never move; replay changes 1.8–2.4
  times a second, all touch marks, against 22 in the video.
- Apple's HealthKit authorization sheet (`HKHealthPrivacyHostAuthorizationViewController`, a remote
  view) replays as an empty white sheet, about 8 % of each run.
- The App Tracking Transparency alert and the keyboard are out of process; the alert is absent and
  the keyboard is a `keyboard` placeholder.
- Walks: 0 SDK holes, longest SDK gap 920 ms; 2 main-thread gaps over 1 s per run.

## Compatibility

| Component | Version used |
| - | - |
| Medito | `2612.5.0`, `356db750` (mock mode) |
| Flutter | 3.50.0 |
| Xcode | 27.1 (Revyl image `ios-macos-26-xcode-27.1`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../wonderous/README.md`](../wonderous/README.md), the other Flutter app
- [`../../../drive/run.py`](../../../drive/run.py)
