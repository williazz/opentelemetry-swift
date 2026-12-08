# Wonderous

**Wonderous** ([gskinnerTeam/flutter-wonderous-app](https://github.com/gskinnerTeam/flutter-wonderous-app)), the Flutter architecture in the replay-gap experiment, is gskinner's animation-heavy Flutter showcase app. Its patch adds `SessionReplay` to the native Runner and the `opentelemetry_session_replay` Flutter plugin to the app, so replay draws Flutter's widgets instead of one placeholder, and `drive/run.py` can drive it unchanged.

```mermaid
flowchart LR
  P[pin.json + sdk.patch]:::y -->|apply.sh| C[app checkout]:::b
  C -->|revyl build, profile replay-eval| B[simulator .app]:::b
  B -->|drive/run.py scenario-wonderous.json| R[run dir]:::y
  R -->|score_run.py --screens screens-wonderous.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository and commit, the architecture, the SDK revision, the Flutter plugin's revision and the Flutter version.
- `sdk.patch`
  - : `git diff` against the pinned commit: adds `ios/Runner/Telemetry.swift`, calls `Telemetry.start()` from `AppDelegate`'s `willFinishLaunchingWithOptions`, and adds `williazz/opentelemetry-swift` to `Runner.xcodeproj` pinned by revision, with products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions` and `SessionReplay`. It adds the plugin to `pubspec.yaml` as a git dependency at `plugin_revision`, whose own `Package.swift` pins the same SDK revision, and `lib/replay_eval.dart`, which `main.dart` calls after `runApp`. `ReplayEval.start` reads `SESSION_REPLAY` and `SESSION_REPLAY_FLUTTER` from native over the `otel.eval` channel, starts Flutter capture unless either is `off`, and reports frame build and raster times every 5 seconds as `eval.flutter.frames` log records.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pinned commit in `<app-dir>`, applies the patch and sets the Runner's package revision. A different `<sdk-revision>` must match the plugin's `Package.swift` pin, or SwiftPM resolves two revisions of one package and fails. The revision defaults to `pin.json`'s. Running it again resets the checkout to the same state; it keeps `.revyl/`.
- `revyl.yaml`
  - : The build profile for the checkout's `.revyl/config.yaml`.
- `scenario-wonderous.json`, `screens-wonderous.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Description

### Build

```bash
./apply.sh ~/wonderous
# .revyl/config.yaml in ~/wonderous: project id plus revyl.yaml's build block
cd ~/wonderous && revyl build --build-profile replay-eval --platform ios --json
```

Revyl's iOS images have no Flutter SDK, so the profile installs Flutter 3.47.1 (upstream CI's version) in `setup_commands` and caches it. Flutter builds for the simulator only in debug mode. The build runs on Revyl's cloud runners in about 2.5 minutes.

`Telemetry.swift` mirrors `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`'s logs, sessions and replay setup and reads the same settings from the environment or launch arguments: `OTEL_EXPORTER_OTLP_ENDPOINT`, `OTEL_SERVICE_NAME`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES`. It exports logs only; `OTEL_EXPORTER_OTLP_HEADERS` is read from the environment alone, by the exporter's default. It starts in `willFinishLaunchingWithOptions` instead of `didFinishLaunching`, which is still before the first scene, so the patch's hunks stay clear of the upstream `AppDelegate` lines.

### Scenario

`wonderous-v1`, 14 steps, about 60 seconds on a fresh install, no account and no network writes: two intro swipes, enter, carousel swipe from the Great Wall to Petra, open Petra's details, scroll the editorial, then the photos, artifacts and timeline tabs, open an artifact and go back, and return home. All 13 actions are touches (5 swipes, 8 taps); in both probe runs 12 of them matched a recorded touch-down, enough for touch alignment.

### Known gaps

Flutter draws every screen into one `CAMetalLayer` in `FlutterView`, with no UIKit view tree below it. Without the plugin (`SESSION_REPLAY_FLUTTER=off`), each replay snapshot is a single full-screen placeholder (`k: "p"`, `lb: "metal"`) and every record's screen is `FlutterViewController`. With it, the Dart walker sends wireframes for text, shapes and images, and the UIKit walk draws them in place of the placeholder. The walker draws colored and decorated boxes, physical models and shapes (as rounded rectangles), paragraphs, editable text and images. Custom painters, shaders and blurs are not drawn. Images are read back at 96 px at most, 4 per walk, only when `privacy.images` is `.content`.

The photos tab has no text, so `screens-wonderous.json` never classifies it. The artifact carousel's swipe lands on a different artifact than the one it starts on; screen anchors use the artifact page's field names, not its title.
