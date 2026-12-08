# Open GPX Tracker

**`eval/apps/gpxtracker`**, part of the replay-fidelity eval, pins
[Open GPX Tracker](https://github.com/merlos/iOS-Open-GPX-Tracker), a GPS track recorder
([App Store](https://apps.apple.com/us/app/open-gpx-tracker/id984503772)), and adds the
`SessionReplay` SDK to it. The app is Swift UIKit: its only screen is a full-screen `MKMapView`
with Apple MapKit tiles, under UIKit buttons and labels, plus table-view sheets for preferences
and saved files. It needs no account. License: GPL-3.0
([`LICENSE.txt`](https://github.com/merlos/iOS-Open-GPX-Tracker/blob/8e14758bec93e38c97ab44d23755339be0d592bd/LICENSE.txt)).

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[Open GPX Tracker checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-gpxtracker.json| R[run dir]:::y
  R -->|score_run.py --screens screens-gpxtracker.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository and commit (the `releases/v1.10.1` tag, the App Store version), the
    architecture, App Store link, license and the SDK revision (`dev/session-replay` 750fb13b).
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by revision
    (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions`, `SessionReplay`) to the `OpenGpxTracker` target, adds
    `OpenGpxTracker/ReplayTelemetry.swift`, and calls `ReplayTelemetry.start()` first in
    `AppDelegate`'s `didFinishLaunchingWithOptions`. `ReplayTelemetry` reads
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` through `setting(_:)`, from the
    environment, then launch-argument `UserDefaults`, like
    `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`. Four other changes make the 2025
    app run on an iOS 27 simulator without a GPS fix:
    - `OpenGpxTracker/SceneDelegate.swift` and a `UIApplicationSceneManifest` in `Info.plist`.
      Apps built with the iOS 27 SDK must adopt the scene life cycle; without it the app exits
      at launch ("UIScene life cycle is required for apps built with this SDK").
    - The app target's deployment target goes from iOS 12 to 15, the SDK's minimum.
    - The app target no longer builds or embeds the watchOS app.
    - The map's fallback centre, used when there is no location, moves from the water of the Bay
      of Panama (8.90, −79.50) to Casco Viejo, Panama City (8.9525, −79.5345), so the map shows
      streets and labels. Revyl simulators report no location.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Fetches the pinned commit alone (depth 1) into `<app-dir>` or reuses it, resets the patched
    files, applies the patch and sets the SDK revision. Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-gpxtracker.json`, `screens-gpxtracker.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/gpxtracker/apply.sh ~/gpxtracker
revyl app create --name otel-replay-gpxtracker --platform ios --json
# write ~/gpxtracker/.revyl/config.yaml: `project: {id: <uuid>}` plus revyl.yaml with your app_id
revyl -C ~/gpxtracker build --build-profile replay --platform ios --json
```

The build runner has SwiftLint, so the app's SwiftLint build phase lints every Swift file under the
source root, including the package checkouts in `build/SourcePackages`, and fails on MapCache's
violations. The profile's setup adds `build` to `.swiftlint.yml`'s `excluded`. The Release
simulator build signs nothing and took about 2 min warm and 7 min cold on `ios-macos-26-xcode-27.1`.

## Screens

`screens-gpxtracker.json` labels four screens; `scenario-gpxtracker.json` names one per step.

| Label | What it is | SDK `scr` |
| - | - | - |
| `location-prompt` | The system location alert over the map. Another process's window, so replay never shows it. | none |
| `map` | The `MKMapView` under the app's chrome: title bar, file, preferences, share and about buttons, timer, speed and distance, scale bar, and Start Tracking, Save and Reset. The standard and satellite map share this label, because only MapKit draws different pixels; the step names say which map type is shown. | `ViewController` |
| `preferences` | The Preferences sheet, a grouped table with the Map Source list. | `PreferencesTableViewController` |
| `files` | The GPX files sheet, empty ("No GPX files"). | `GPXFilesTableViewController` |

MapKit draws the map's street, place and water labels itself, so they are video-only text and no
screen uses them as anchors.

## Scenario

`gpxtracker-v1`, 20 steps over about 85 s on an iPhone 18 Pro Max (440 × 956 pt):

1. Wait 11 s for cold launch on the standard map at Casco Viejo, under the system location prompt,
   then allow location while using the app. The simulator has no location, so the status reads
   "Not getting location" and the map stays put.
2. Pan the standard map east, south, west and north with 600 ms swipes, then fling it west.
3. Open Preferences, pick Apple Satellite, scroll the sheet, and close it to the satellite map.
4. Pan the satellite map west, north and east.
5. Open Preferences again, pick Apple Mapkit, and close it to the standard map.
6. Open the empty GPX files sheet, close it, and pan the standard map south.

The map never zooms: the app has no zoom control, and `run.py` has no pinch or double-tap. The
map stays at the app's launch span (0.005° by 0.005°, about 550 m across), so pans change the
centre only, and the map type changes twice. Tile loading after each pan depends on the network.

## Compatibility

| Component | Version used |
| - | - |
| Open GPX Tracker | `releases/v1.10.1` `8e14758b` (2025-12-21) |
| Xcode | 27.1 (Revyl image `ios-macos-26-xcode-27.1`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
- [`../organicmaps/README.md`](../organicmaps/README.md), a map app whose map is a Metal view
- `Sources/Instrumentation/SessionReplay/README.md`
