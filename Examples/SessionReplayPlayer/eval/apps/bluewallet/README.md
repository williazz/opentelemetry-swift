# BlueWallet

**BlueWallet** ([BlueWallet/BlueWallet](https://github.com/BlueWallet/BlueWallet), MIT) is a
Bitcoin and Lightning wallet published on the App Store
([BlueWallet - Bitcoin Wallet](https://apps.apple.com/us/app/bluewallet-bitcoin-wallet/id1376878040)).
It is the eval's commercial React Native app: React Native 0.88.1 with the New Architecture (Fabric,
bridgeless; `RCTNewArchEnabled` is true in `Info.plist`), CocoaPods and React Navigation native
stacks, with a Swift `AppDelegate` and `SceneDelegate`. It needs no account: wallets live on the
device, so every screen in the scenario is reachable with no sign-in.

```mermaid
flowchart LR
  P[pin.json<br/>tag v8.0.4]:::y -->|apply.sh| C[BlueWallet checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml:<br/>npm ci, pod install, xcodebuild| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-bluewallet.json| R[run dir]:::y
  R -->|score_run.py --screens screens-bluewallet.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, release tag `v8.0.4` (the App Store version) and its commit, the
    architecture, the App Store link, the license and the SDK revision.
- `sdk.patch`
  - : `git diff` against the pinned commit. In `ios/BlueWallet.xcodeproj/project.pbxproj` it adds the
    `opentelemetry-swift` package by revision with the products `OpenTelemetryApi`,
    `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions` and `SessionReplay` on the
    `BlueWallet` target, adds `ios/BlueWallet/ReplayTelemetry.swift`, and drops the three Bugsnag
    upload build phases (see Build). `AppDelegate.swift` calls `ReplayTelemetry.start()` first in
    `didFinishLaunchingWithOptions`. `ReplayTelemetry` reads `OTEL_EXPORTER_OTLP_ENDPOINT`,
    `SESSION_REPLAY` (`off` disables), `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and
    `SESSION_REPLAY_TOUCHES` from the environment, then from launch-argument `UserDefaults`, like
    `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`. It exports logs only.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pin in `<app-dir>` (cloning it the first time), resets tracked files, removes
    untracked ones (ignored ones such as `node_modules` and `.revyl/` stay), applies `sdk.patch` and
    points the package at `<sdk-revision>`, by default `pin.json`'s. Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.

## Build

```bash
eval/apps/bluewallet/apply.sh ~/.capy/work/apps/bluewallet
cd ~/.capy/work/apps/bluewallet && revyl init -y   # then replace the build: block with revyl.yaml's, with your app id
revyl build --build-profile replay --platform ios --json
```

Nothing runs on Linux beforehand: the runner's `setup_commands` run `npm ci` (whose `postinstall`
applies the app's `patches/` with patch-package) and `pod install`, and `xcodebuild` builds the
Release configuration for the simulator, which bundles the JavaScript into the app, so no Metro
server is needed. The profile pins `ios-macos-26-xcode-27.1`; the first cloud build took 5 min 36 s.

The patch removes the `Upload source maps to Bugsnag` and two `Upload Bugsnag dSYM` build phases:
with BlueWallet's API key in `Info.plist` they would upload this build's symbols to BlueWallet's
Bugsnag project. At run time the scenario's `launch_env` sets `donottrack=1`, the app's own
Do Not Track setting, so neither the native nor the JavaScript side starts Bugsnag.
