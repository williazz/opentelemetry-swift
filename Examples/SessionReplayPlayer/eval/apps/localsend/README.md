# LocalSend

**LocalSend** ([localsend/localsend](https://github.com/localsend/localsend)), on the App Store as "LocalSend", is an open-source Flutter app that shares files between nearby devices without a server. Its Material UI (tabs, lists, switches, text fields) complements Wonderous' illustration-heavy screens in the Flutter replay eval. `apply.sh` adds the replay eval without editing the Xcode project: two Flutter plugins pull in OpenTelemetry Swift through Swift Package Manager.

```mermaid
flowchart LR
  P[pin.json + apply.sh]:::y -->|copies plugins, patches main.dart, Podfile| C[app checkout]:::b
  C -->|revyl build, profile replay-eval| B[simulator .app]:::b
  B -->|drive/run.py scenario-localsend.json| R[run dir]:::y
  R -->|score_run.py, motion_score.py, flutter_cost.py| S[eval/*.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, commit and subdirectory, the SDK revision and the Flutter version.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pinned commit, copies `flutter/opentelemetry_session_replay` and `eval/flutter/otel_eval_telemetry` into `app/otel/` with both `Package.swift` files pinned to the SDK revision, adds them to `pubspec.yaml`, calls `ReplayEval.start()` after `runApp`, and raises the iOS deployment target to 15.0 in the Runner project and Podfile. Running it again resets the checkout; it keeps `.revyl/`.
- `revyl.yaml`
  - : The build profile. It installs Flutter 3.47.1 and Rust (LocalSend builds a Rust library through cargokit), both cached.
- `scenario-localsend.json`, `screens-localsend.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Description

### Build

```bash
./apply.sh ~/localsend
# .revyl/config.yaml in ~/localsend: project id plus revyl.yaml's build block, app otel-replay-localsend
cd ~/localsend && revyl build --build-profile replay-eval --platform ios --json
```

The measured build is Revyl build `606d75a2-e34f-4674-8455-8d9499b2c7b1` (LocalSend 2da80e78, SDK fb93a9aa, plugin and eval plugin from this branch at 1b87b635).

The first build adds Swift Package Manager integration to the Runner project; plugins without Swift Package Manager support still build through CocoaPods.

### Telemetry

`otel_eval_telemetry` starts OpenTelemetry logs, sessions and `SessionReplayInstrumentation` when the engine registers plugins, from the same launch settings as `Examples/HackerNewsDemo`'s `Telemetry.swift`. Its Dart side asks native for `SESSION_REPLAY` and `SESSION_REPLAY_FLUTTER` over the `otel.eval` channel, since Revyl's launch settings never reach Dart's `Platform.environment`, starts `SessionReplay` unless either is `off`, and emits Flutter frame timings and walk statistics every 5 s as `eval.flutter.frames` log records, which `eval/flutter_cost.py` reads.

`ReplayEval.start()` runs after `runApp`: LocalSend installs a test-driver binding (marionette) in `preInit`, and any earlier `WidgetsFlutterBinding.ensureInitialized()` makes it fail at launch.
