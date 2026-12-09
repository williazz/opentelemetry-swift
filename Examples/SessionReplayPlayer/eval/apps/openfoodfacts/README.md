# Open Food Facts

**`eval/apps/openfoodfacts`**, part of the replay-fidelity eval, pins Open Food Facts, a published
App Store product-database app ([App Store](https://apps.apple.com/us/app/open-food-facts-product-scan/id588797948),
[openfoodfacts/smooth-app](https://github.com/openfoodfacts/smooth-app), Apache-2.0), and adds the
`SessionReplay` SDK and the fork's Flutter plugin to it. The app is Flutter: Dart draws every screen into one `FlutterView`
Metal layer, and the native side is a Swift `FlutterAppDelegate` with plugins. It tests replay of
an image- and text-heavy product catalog (search results with photos, nutrition panels, a photo
grid and a full-screen photo viewer). Logged out, it reads the public Open Food Facts API; search
and product pages need no account.

```mermaid
flowchart LR
  P[pin.json] --> A[apply.sh]
  S[sdk.patch] --> A
  A --> C[smooth-app checkout + SDK]
  C -->|revyl build: Flutter 3.44.8, pub get, rive_native, pod install, flutter build ios --simulator| B[simulator .app]
  B -->|drive/run.py + scenario-openfoodfacts.json| R[run dir]
  R -->|score_run.py + screens-openfoodfacts.json| E[eval/summary.json]
```

## Files

- `pin.json`
  - : The app repository, release tag `v4.24.0` (the App Store version, 4.24) and commit, the
    architecture, the license with a permalink to it, the Flutter version upstream pins
    (`flutter-version.txt`), and the default SDK revision, which must contain
    `flutter/opentelemetry_session_replay` (7320da63 or later).
- `sdk.patch`
  - : `git diff` against the pinned commit, all under `packages/smooth_app/ios`. It adds the fork
    as a Swift package pinned by revision (products `OpenTelemetryApi`, `OpenTelemetrySdk`,
    `OpenTelemetryProtocolExporterHTTP`, `Sessions`, `SessionReplay`) to the `Runner` target, a
    `ReplayTelemetry` enum in `Runner/ReplayTelemetry.swift` called first in
    `AppDelegate.application(_:didFinishLaunchingWithOptions:)`, raises the Runner deployment
    target from 13.0 to 15.5 (the Podfile's platform; the SDK needs iOS 15), and points the
    Podfile at the CocoaPods CDN instead of a full clone of the Specs git repository.
    `ReplayTelemetry` reads `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`,
    `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the
    environment, then from launch-argument `UserDefaults`, as
    `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift` does, so `drive/run.py` works
    unchanged. `SESSION_REPLAY_TRACE` is read by the SDK itself.
- `apply.sh <app-dir> [sdk-revision]`
  - : Clones the app at the pin, resets the files the patch and the plugin touch, applies the patch,
    sets the SDK revision in `project.pbxproj` and adds the Flutter plugin at the same revision to
    `packages/smooth_app` with `../flutter_replay_plugin.py`, started after `runApp` in
    `lib/main.dart`'s `launchSmoothApp`, which the App Store entry point
    `lib/entrypoints/ios/main_ios.dart` calls. `.revyl/` is kept. Rerunning it is safe.
- `../flutter_replay_plugin.py <package-dir> <sdk-revision> <dart-file>...`
  - : Shared with the other Flutter apps. Vendors the fork's `flutter/opentelemetry_session_replay`
    plugin at `<sdk-revision>` into `<package-dir>/third_party/`, rewrites its `Package.swift`
    `opentelemetry-swift` revision to the same commit (the app's own package reference names it too,
    or SwiftPM resolves two revisions of one package and fails), adds it to `pubspec.yaml` as a
    `path:` dependency, and calls `SessionReplay.start()` after each `runApp(...)` in the given files.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-openfoodfacts.json`, `screens-openfoodfacts.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/openfoodfacts/apply.sh ~/openfoodfacts
revyl app create --name otel-replay-openfoodfacts --platform ios --json
cd ~/openfoodfacts && revyl init -y --force   # writes .revyl/config.yaml with project.id
# merge revyl.yaml's build block into .revyl/config.yaml and set app_id
revyl build --build-profile replay --platform ios --json
```

The Revyl project is the repository root, not `packages/smooth_app`, because the app has path
dependencies on `packages/app_store` and `packages/scanner`; `revyl init` refuses the root without
`--force`. Revyl's images have no Flutter 3.44.8 (the Xcode 26.6 image has a newer Flutter in
`~/flutter`, whose `flutter_localizations` needs `intl` 0.20.3 against the app's pinned 0.20.2), so
setup clones 3.44.8 into `~/flutter-3.44.8` and caches it. Setup then follows upstream's App Store
workflow (`.github/workflows/ios-release-to-org-openfoodfacts-scanner.yml`): `flutter pub get`,
`dart run rive_native:setup --platform ios`, `flutter precache --ios`, and a fresh `pod install`
(the committed `Podfile.lock` is stale). Flutter 3.44 resolves the plugins through Swift Package
Manager, so CocoaPods installs only `Flutter`. The build is `flutter build ios --debug --simulator
-t lib/entrypoints/ios/main_ios.dart`, the App Store entry point; Flutter builds for the simulator
only in debug mode, so the app shows the DEBUG banner and Dart runs JIT. Xcode signs the simulator
app ad hoc, which the app's keychain-backed secure storage needs. A cloud build took 4 min 39 s.

The profile pins `ios-macos-26-xcode-26.6`: the app delegate has no scene life cycle, and Xcode
27 images build apps that UIKit refuses to launch without one.

## Scenario

`openfoodfacts-v1`, 26 steps over about 56 s after a 12 s launch wait, on an iPhone 18 Pro Max
(440 × 956 pt): 21 taps, 4 swipes and one typed search, no account and no network writes.

1. Onboarding: Continue on the welcome page, then Next through the country page (United States
   preselected), the health and eco example cards and the preferences page. The fresh install
   asks for neither camera nor analytics consent on this path, and the scanner is never opened.
2. Open the search field, type `nutella`, search; open the first result (the 1 kg Nutella jar).
3. Health tab, open the Nutri-Score panel, scroll it, back.
4. Open the product photos, open the nutrition photo, swipe to the next photo, back, scroll the
   photo grid, back.
5. Back to the results, the search history and home; Lists tab; Community tab and scroll it.

The product and its photos come from the live Open Food Facts database, so they can change between
runs, but the Nutella entry is old and stable. Nothing is edited, priced, or logged in.

## Known gaps

The Flutter plugin walks the widget tree and draws text, shapes, icons and image boxes in place of
the Flutter view's Metal layer; a scratch run on SDK 7320da63 (traced, build `3e606560`) recovered
the onboarding, search, product and Nutri-Score text (matched text recall 0.76). See the plugin's
README for what it doesn't draw (`CustomPaint`, shaders, platform views).

Before the plugin, from three runs on build `8e951991` (SDK c614f6f2, seed 20261208, n = 3, medians):

- Flutter draws every screen into one `CAMetalLayer` in `FlutterView`, so each snapshot is a single
  full-screen `metal` placeholder, every record's screen is `FlutterViewController`, and mutations
  carry only touch samples. Text recall and screen agreement are 0 on every screen.
- Pixel diff tracks how far each page is from the placeholder's grey: the photo viewer (a black
  page) reads 0.58 to 0.81, the photo grid 0.61, the orange product header and colored panels about
  0.25, and the light onboarding and home pages 0.08 to 0.22.
- Nothing moves: replay changes 0.4 to 0.8 times a second in motion windows against 23 to 25 in
  the video, and 26 to 28 of 30 to 32 video changes have no replay change. Page pushes, the loading
  dialog, scrolls and the photo swipe are invisible.
- The keyboard is out of process and appears as a `keyboard` placeholder.
- The app is a debug build (the only simulator build Flutter makes), so it shows the DEBUG banner
  and runs Dart JIT.

## Compatibility

| Component | Version used |
| - | - |
| Open Food Facts | `v4.24.0`, `803e0885` |
| Flutter | 3.44.8 |
| Xcode | 26.6 (Revyl image `ios-macos-26-xcode-26.6`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
- [`../wonderous/README.md`](../wonderous/README.md), the other Flutter app
