# OSS Weather (NativeScript)

**`eval/apps/oss-weather`**, part of the replay-fidelity eval, pins OSS Weather, a published App
Store weather app ([App Store](https://apps.apple.com/us/app/oss-weather/id1499117252),
[ossappscollective/oss-weather](https://github.com/ossappscollective/oss-weather), MIT), and adds
the `SessionReplay` SDK to it. It is a NativeScript 9 app written in Svelte 5 (svelte-native):
NativeScript creates UIKit views from JavaScript (`Label` → `NLabel`, a `UILabel` subclass;
`CollectionView` → `UICollectionView`), and the app adds the nativescript-community plugins, among
them `ui-canvas`, whose `CanvasView` draws text and charts in `drawRect:` (`UICustomCanvasView`).
It is the frameworks eval's NativeScript app (thesis-frameworks.md on
`dev/session-replay-frameworks`, 44b9dce3). It needs no account: weather comes from Open-Meteo
without a key once a location is set.

```mermaid
flowchart LR
  P[pin.json] --> A[apply.sh]
  S[sdk.patch] --> A
  A --> C[OSS Weather checkout + SDK]
  C -->|revyl build: yarn 4, Akylas ns CLI, ns prepare ios, xcodebuild| B[simulator .app]
  B -->|drive/run.py + scenario-oss-weather.json| R[run dir]
  R -->|score_run.py + screens-oss-weather.json| E[eval/summary.json]
```

## Why this app

It is on the NativeScript showcase (nativescript.org/showcase), its source is public and current
(the App Store's 3.03.0, released 2026-12-04, is tag `ios/alpha/3.03.0/171`), and every screen
shows live content without an account.

## Files

- `pin.json`
  - : The app repository, release tag and commit, the architecture, the license, and the SDK
    revision.
- `sdk.patch`
  - : `git diff` against the pinned commit:
    - `nativescript.config.js` adds the fork as an `ios.SPMPackages` entry pinned by revision
      (`version: '#<sha>'`; products `OpenTelemetryApi`, `OpenTelemetrySdk`,
      `OpenTelemetryProtocolExporterHTTP`, `Sessions`, `SessionReplay`), which `ns prepare` adds
      to the generated Xcode project.
    - `App_Resources/iOS/src/ReplayTelemetry.swift` reads `OTEL_EXPORTER_OTLP_ENDPOINT`,
      `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and
      `SESSION_REPLAY_TOUCHES` from the environment, then from launch-argument `UserDefaults`, as
      `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift` does. With
      `SESSION_REPLAY_CLASS_HISTOGRAM=on` it also logs, 15, 30, 45, 60 and 75 s after launch, a
      `session.replay.eval.class_histogram` record: the classes of every visible view and of
      layers no view owns, and which of them override `draw(_:)`.
    - `App_Resources/iOS/src/ReplayBoot.m` starts it: NativeScript's app delegate is a
      JavaScript class, so a `+load` observer of `UIApplicationDidFinishLaunchingNotification`
      calls `ReplayTelemetry.start()` when launch finishes, before the first frame is committed.
    - `package.json`'s `postinstall` skips `git submodule update` when there is no `.git` (the
      build runner has none).
- `apply.sh <app-dir> [sdk-revision]`
  - : Clones the app at the pin, vendors its `tools` submodule (Akylas's app-tools) as plain files
    so `revyl build` uploads it, applies the patch and sets the SDK revision.
- `revyl.yaml`
  - : The `replay` build profile.
- `scenario-oss-weather.json`, `screens-oss-weather.json`
  - : The `drive/run.py` tour and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/oss-weather/apply.sh ~/oss-weather
revyl app create --name otel-replay-ossweather --platform ios --json
# copy revyl.yaml to ~/oss-weather/.revyl/config.yaml; fill in project.id and app_id
revyl -C ~/oss-weather build --build-profile replay --platform ios --json
```

The profile follows the app's release workflow (`ossappscollective/app-tools`
`release_ios.yml`): corepack yarn 4.18, CocoaPods with the `cocoapods-acknowledgements` plugin
the Podfile requires (and the `xcodeproj` gem the CLI's xcconfig merge needs), Akylas's
NativeScript CLI fork 9.2.4, `yarn install`, then `ns prepare ios --release --env.adhoc
--env.playStoreBuild=0` with `.env.ci` loaded (it sets `APP_ID`; without it the app has no bundle
id and won't install). `xcodebuild` builds the generated workspace's scheme in Release for the
generic iOS Simulator with `CODE_SIGNING_ALLOWED=NO`, on `ios-macos-26-xcode-26.6`. Cloud builds
take 3–4 minutes.

Build version id: `cae3b732-081f-4dd3-8dee-d8741e46654c` (job `b37b71dc`), SDK `6d1f1fa0`.

## Scenario

`ossweather-v1`, 19 steps over about 85 s on an iPhone 18 Pro Max (440 × 956 pt): a 10 s launch
wait on "Choose a location", `revyl device set-location` to Paris (a new `location` step in
`drive/run.py`), Search location and type "Paris" (the text field and keyboard), close, My
location and Allow While Using App, scroll the forecast, open a day, its Chart and Windy tabs,
back, the overflow menu, Preferences, scroll the settings list, Units, flip "Use decimal for
temperature", back twice. Forecast values are live, so they differ between runs; labels don't.

## Known gaps

Measured runs `nsm01`, `nsm02` and `nsm04` (seed 49753) put OSS Weather at **partial**: median
text recall 0.52 and screen agreement 0.94. Recall by screen (`nsm04`): settings 1.0, units 0.96,
choose 0.85, day 0.61, menu 0.55, search 0.5, forecast 0.19.

- Canvas-drawn text
  - : The forecast and day pages draw their rows in `UICustomCanvasView.drawRect:` (ui-canvas)
    inside `CollectionViewCell`s: 21 such views on the forecast, 13 on a day. The wireframe has
    their frames but no text, so the rows replay blank apart from the weather icons, and the
    hourly chart is missing.
- Icon-font glyphs
  - : Icons are `NLabel`s whose text is a Material Design Icons code point (private use area,
    such as U+F0437). They are captured as text and replay as bars, since the viewer has no such
    font.
- Popover
  - : The overflow menu replays as a large grey capsule with faded text.
- Keyboard
  - : The keyboard is a placeholder, as on every iOS app; the search bubble and the blue check
    button are missing.

`UILabel`, `UISwitch` and plain `UIView` backgrounds are captured as in a UIKit app. The trace run
`nsm03` showed no walk holes (185 walks; the longest SDK gap, 881 ms, is at launch).

## Compatibility

| Component | Version used |
| - | - |
| OSS Weather | `ios/alpha/3.03.0/171`, `06be9089` (App Store 3.03.0) |
| NativeScript | `@akylas/nativescript` 9.1.4 (core), `@nativescript/ios` 9.1.0, CLI `@akylas/nativescript-cli` 9.2.4 |
| Xcode | 26.6 (Revyl image `ios-macos-26-xcode-26.6`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |
