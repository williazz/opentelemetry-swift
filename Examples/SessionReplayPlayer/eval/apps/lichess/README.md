# Lichess

**`eval/apps/lichess`**, part of the replay-fidelity eval, pins **Lichess** ([lichess-org/mobile](https://github.com/lichess-org/mobile), [App Store](https://apps.apple.com/us/app/lichess/id1662361230), GPL-3.0-or-later) at the App Store release and adds the `SessionReplay` SDK to its native Runner and the fork's Flutter plugin to the app, so `drive/run.py` and `score_run.py` can score replay on a Flutter game whose chessboard is custom-drawn and animated.

```mermaid
flowchart LR
  P[pin.json + sdk.patch]:::y -->|apply.sh| C[app checkout]:::b
  C -->|revyl build, profile replay| B[simulator .app]:::b
  B -->|drive/run.py scenario-lichess.json| R[run dir]:::y
  R -->|score_run.py --screens screens-lichess.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, the `v0.31.10` tag and commit (App Store version 0.31.10), the architecture, the license with its permalink, the Flutter version, and the default SDK revision, which must contain `flutter/opentelemetry_session_replay` (7320da63 or later).
- `sdk.patch`
  - : `git diff` against the pinned commit: adds `ios/Runner/Telemetry.swift`, calls `Telemetry.start()` from `AppDelegate`'s `willFinishLaunchingWithOptions`, and adds `williazz/opentelemetry-swift` to `Runner.xcodeproj` pinned by revision, with products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions` and `SessionReplay`.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pinned commit in `<app-dir>`, applies the patch, sets the package revision, by default `pin.json`'s, and adds the Flutter plugin at the same revision with `../flutter_replay_plugin.py`, started after `runApp` in `lib/src/bootstrap.dart`. Running it again resets the checkout to the same state; it keeps `.revyl/`.
- `../flutter_replay_plugin.py <package-dir> <sdk-revision> <dart-file>...`
  - : Shared with the other Flutter apps. Vendors the fork's `flutter/opentelemetry_session_replay`
    plugin at `<sdk-revision>` into `<package-dir>/third_party/`, rewrites its `Package.swift`
    `opentelemetry-swift` revision to the same commit (the app's own package reference names it too,
    or SwiftPM resolves two revisions of one package and fails), adds it to `pubspec.yaml` as a
    `path:` dependency, and calls `SessionReplay.start()` after each `runApp(...)` in the given files.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`, with `app_id: <revyl-app-id>` as the placeholder.
- `scenario-lichess.json`, `screens-lichess.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Description

### Build

```bash
./apply.sh ~/lichess
# ~/lichess/.revyl/config.yaml: project.id (any UUID) plus revyl.yaml with your app_id
cd ~/lichess && revyl build --build-profile replay --platform ios --json
```

The profile pins `ios-macos-26-xcode-27.1`; the app uses the UIScene lifecycle (`FlutterSceneDelegate`), so the Xcode 27 runtime check passes. Revyl's image has Flutter 3.47.7 at `~/flutter`, older than the 3.50.1 the app's `pubspec.yaml` pins, so setup clones 3.50.1 into `~/flutter-3.50.1` and caches it with `~/.pub-cache`. Setup then runs `flutter pub get` and `dart run build_runner build`, because the generated `*.g.dart` and `*.freezed.dart` files are not committed. The build passes `LICHESS_HOST=lichess.org` and `LICHESS_WS_HOST=socket.lichess.org` as dart-defines, as the release Fastfile does; the defaults point at `lichess.dev`. `LICHESS_WS_SECRET` stays unset, which only breaks login.

The profile turns Xcode's compilation cache off (`REVYL_XCODE_COMPILATION_CACHE_ENABLED: "0"`). With it on, the build fails on `Could not find incbin file 'nn-61e7af4bb97d.nnue'`: `multistockfish_light` embeds its Stockfish net with an inline-assembly `.incbin`, which the cached compile does not see. Flutter builds for the simulator only in debug mode, so the app shows Flutter's DEBUG banner. The cold build took about 6 minutes.

`Telemetry.swift` is Wonderous's, with the service name `Lichess`: `OTEL_EXPORTER_OTLP_ENDPOINT`, `OTEL_SERVICE_NAME`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` come from the environment, then launch-argument `UserDefaults`.

### Scenario

`lichess-v1`, 32 steps, about 86 seconds after the 12-second launch wait, logged out, with no network writes beyond anonymous reads. Each session is a fresh install, so the app asks for notification permission on launch; the scenario declines it. It opens More, then the analysis board, and plays 1. e4 e5 2. Nf3 Nc6 by tapping squares, steps one move back and forward. It opens the Puzzles tab and the puzzle of the day, taps the hint, attempts a move (the bishop on f6 to d4, the first move of the 2026-12-08 puzzle; on other days the taps land on squares and change nothing), then views the solution. It opens Watch and Bullet TV for 8 seconds of a live game, then Settings, Theme and Board, picks the Blue board, goes back to Theme and returns Home. Coordinates are points on the iPhone 18 Pro Max (440×956). 30 of the 31 touches match a recorded touch-down; the first, on the system alert, does not reach the app.

Bullet TV and the home tournaments list are live, so their content differs per run. The daily puzzle changes every day; the move steps are the only ones that depend on it.

### Known gaps

The Flutter plugin draws Lichess's widgets (text, shapes, icons, image boxes) in place of the Flutter view's Metal layer; a scratch run on SDK 7320da63 (traced, build `07c621e0`) replays the tab labels, menus and settings text. The rest of this section and the Results below are from before the plugin, on SDK c614f6f2.

Flutter draws every screen into one `CAMetalLayer` in `FlutterView`, with no UIKit view tree below it. Each replay snapshot is a single full-screen placeholder (`k: "p"`, `lb: "metal"`), every record's screen is `FlutterViewController`, and mutations carry only touch samples. So text recall, box precision and screen agreement are 0, every video change is missing in the replay, the V1 and step viewers score the same, and edge SSIM (about 0.65) comes from a blank replay against the recording's edges. Piece animations, the live TV board and its clocks, and the board theme change are all absent. The notification permission alert is a system window over the Flutter splash and is not in the replay either.

## Results

n = 3 (`lch01`–`lch03`, seed 4917, build `c69ebd9e-63cb-4b00-a536-36d6fda2f63b`, SDK `c614f6f2`), median [range]:

| Metric | Value |
|---|---|
| V1 pixel diff, motion / still | 0.239 [0.237, 0.247] / 0.240 [0.240, 0.245] |
| Edge SSIM, V1 all samples | 0.669 [0.666, 0.669] |
| Touches matched | 30/31 in every run |
| Video latency D | 1108 ms [1038, 1160] |
| Text recall / screen agreement | 0 / 0 |
| Missing in replay | every video change (38, 42, 38) |
| Replay records per minute | 20.3 [18.4, 21.5] |
| Main-thread share | 0.0005 [0.0003, 0.0005] |
| SDK holes / longest SDK gap | 0 / 920 ms [880, 920] |
