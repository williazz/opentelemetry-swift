# BikeShareLive (Kotlin Multiplatform, native UI)

**`eval/apps/bikeshare`**, part of the replay-fidelity eval, pins BikeShareLive, a published App
Store bike-share browser built with Kotlin Multiplatform
([App Store](https://apps.apple.com/us/app/bikesharelive/id1620668764),
[joreilly/BikeShare](https://github.com/joreilly/BikeShare), Apache-2.0), and adds the
`SessionReplay` SDK to it. Its data, view models and repositories are shared Kotlin (Ktor, Room,
kotlin-inject), compiled by Kotlin/Native and exposed to Swift by Swift Export as the `Common`
module; its iOS UI is SwiftUI (`NavigationStack`, `LazyVStack` cards, `.searchable`, a `TabView`
and a MapKit `Map`) hosted in a `UIHostingController` by a UIKit scene delegate. It is the Kotlin
Multiplatform with native UI arm of `thesis-frameworks.md`. Logged out it shows live
[CityBikes](https://api.citybik.es/v2/) data; there is no account.

```mermaid
flowchart LR
  P[pin.json] --> A[apply.sh]
  S[sdk.patch] --> A
  A --> C[BikeShare checkout + SDK]
  C -->|"revyl build: JDK 17, xcodebuild runs Gradle (Kotlin/Native, Swift Export)"| B[simulator .app]
  B -->|drive/run.py + scenario-bikeshare.json| R[run dir]
  R -->|score_run.py + screens-bikeshare.json| E[eval/summary.json]
```

## Why this app

The brief named candidates; each was checked against "App Store, public source, native UI, content
logged out":

- [Confetti](https://apps.apple.com/us/app/confetti/id1660211390) (joreilly/Confetti) is on the App
  Store, but its iOS UI is Compose Multiplatform inside a `UIViewControllerRepresentable`
  (`iosApp/iosApp/ConfettiApp.swift`, `MainViewControllerKt.MainViewController`), so it belongs to
  the Compose arm, not this one.
- Kotlin/kmp-production-sample (KMM RSS Reader) is SwiftUI, but the App Store search API returns
  no listing for it any more, though JetBrains' 2021 post says it was published.
- BikeShareLive, by the same author, is SwiftUI over shared Kotlin, on the App Store (bundle `dev.johnoreilly.BikeShare`, the
  same as the repo's `fastlane/Appfile`; 1.0.2, 2026-01-12), and its `main` builds in CI on every push (`.github/workflows/ios.yml`). It was
  picked. It is small: one window, four screens.

## Files

- `pin.json`
  - : The app repository and commit (`main` 4d3dc57b, 2026-11-21; the repo has no tags), the
    architecture, the license with a permalink, and the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by revision
    (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions`, `SessionReplay`) to the `BikeShare` target, its `Package.resolved` pins (as Xcode
    26.6 resolved them on the build image), and a `ReplayTelemetry` enum in
    `ios/BikeShare/BikeShare/AppDelegate.swift`, called first in
    `application(_:didFinishLaunchingWithOptions:)`. It reads `OTEL_EXPORTER_OTLP_ENDPOINT`,
    `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and
    `SESSION_REPLAY_TOUCHES` from the environment, then from launch-argument `UserDefaults`, as
    `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift` does, so `drive/run.py` works
    unchanged. `SESSION_REPLAY_TRACE` is read by the SDK itself.
- `apply.sh <app-dir> [sdk-revision]`
  - : Clones the app at the pin, resets its tracked files, applies the patch and sets the SDK
    revision in `project.pbxproj` and `Package.resolved`. Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-bikeshare.json`, `screens-bikeshare.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/bikeshare/apply.sh ~/bikeshare
revyl app create --name otel-replay-bikeshare --platform ios --json
# copy revyl.yaml to ~/bikeshare/.revyl/config.yaml; fill in project.id (any UUID) and app_id
revyl -C ~/bikeshare build --build-profile replay --platform ios --json
```

The target's first build phase runs `./gradlew :ios-export:embedSwiftExportForXcode`, which builds
the shared Kotlin for `iosSimulatorArm64` and generates the `Common` Swift module, so the runner
needs a JDK. The profile's `setup_commands` download Temurin 17 (the app's CI uses JDK 17) to
`$HOME/jdk17`, and the build command exports `JAVA_HOME` for `xcodebuild`. Gradle 9.6.1 and
Kotlin 2.5.0-Beta2 download their own toolchains. Then `xcodebuild` builds the `BikeShare` scheme in
Release for the generic iOS Simulator with `CODE_SIGNING_ALLOWED=NO`. The first cloud build took
7 min (build `22bd369f`). The profile pins `ios-macos-26-xcode-26.6`; the app has a scene delegate,
so a 27.x image should work too, but was not tried.

## Scenario

`bikeshare-v1`, 18 steps over about 77 s on an iPhone 18 Pro Max (440 × 956 pt): a 12 s launch
wait, 7 swipes, 6 taps and one typed search.

1. Scroll the country list twice, then back to the top (three swipes down, so the search field's
   filtered result is on screen).
2. Type `Ireland` into the search field and open Ireland's networks.
3. Open Dublin (dublinbikes), scroll its stations twice, open the Map tab and return to List.
4. Back to the networks, open Cork (TFI Bikes) and scroll it.
5. Back to the networks and back to the search results.

Country names, Ireland's five networks and the station names (sorted by name) are stable; bike and
slot counts are live and are not anchors. The keyboard stays up from step 2 to the end on the
search screen; it is out of process.

## Known gaps

From three runs on build `22bd369f` (seed 49750, n = 3, plus one `SESSION_REPLAY_TRACE=on` run):

- Text recall is 1.0 and screen agreement 0.92 in every run; the misses are transitions and the
  map. SwiftUI text resolves through the SDK's display-list read.
- **Back navigation shows the popped screen.** For about 1 s after each back tap the replay keeps
  the popped stations list under the networks list, with both nav titles drawn on top of each
  other (`Ireland` over `dublinbikes`, `Ireland` over `cork`).
- **Scrolling back to the top draws text as grey bars** and the list sits about 110 pt low for a
  few frames, while the large title re-expands.
- **The MapKit map is a flat beige rectangle**: no tiles, no labels, no pins (the pins are SwiftUI
  `MapPin` annotations). Map frames read screen `unknown`, text recall 0.2.
- **Flag emoji** draw as grey squares, or as the player's `NO GLYPH` box on some frames.
- The keyboard is a `keyboard` placeholder, as expected.

## Compatibility

| Component | Version used |
| - | - |
| BikeShare | `main` `4d3dc57b` |
| Kotlin | 2.5.0-Beta2, Compose Multiplatform 1.12.2 (Android/desktop only), Swift Export |
| JDK on the runner | Temurin 17 |
| Xcode | 26.6 (Revyl image `ios-macos-26-xcode-26.6`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- `eval/apps/unity/README.md` on `dev/session-replay-eval-unity`, the Unity arm (unmeasured) and the GPU-host fallback design
- `Sources/Instrumentation/SessionReplay/docs/eval/thesis-frameworks.md` on `dev/session-replay-frameworks`
