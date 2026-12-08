# Organic Maps

**`eval/apps/organicmaps`**, part of the replay-fidelity eval, pins
[Organic Maps](https://github.com/organicmaps/organicmaps), the offline maps app
([App Store](https://apps.apple.com/us/app/organic-maps-offline-maps-gps/id1567437057)), and adds
the `SessionReplay` SDK to it. The app is Objective-C++ and Swift UIKit over a C++ core: the map
is a Metal view drawn by the core's drape engine, with pan, fling and zoom motion, under UIKit
chrome, bottom sheets and pushed table screens. It needs no account. License: Apache-2.0
([`LICENSE`](https://github.com/organicmaps/organicmaps/blob/389c466cf6c90d229cf2256b011a822fe6f36cee/LICENSE)).

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[Organic Maps checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-organicmaps.json| R[run dir]:::y
  R -->|score_run.py --screens screens-organicmaps.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository and commit (master HEAD on 2026-12-08, "Release notes 2026.12.02"; the
    repository's newest iOS tag is from 2025), the architecture, App Store link, license and the
    SDK revision.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by revision
    (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions`, `SessionReplay`) to the `OMaps` target, adds
    `iphone/Maps/Core/AppDelegate/ReplayTelemetry.swift`, and calls `[ReplayTelemetry start]`
    first in `MapsAppDelegate.mm`'s `didFinishLaunchingWithOptions`, through the target's
    generated `SwiftBridge.h`. The class reads `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`,
    `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the
    environment, then launch-argument `UserDefaults`, like
    `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Fetches the pinned commit alone (depth 1, blobless; the full repository is about 10 GB) into
    `<app-dir>` or reuses it, resets the patched files, applies the patch and sets the SDK
    revision. It also writes `.revyl/submodules.txt` (the `3party/` submodules' URLs and pinned
    commits) and copies `revylignore` to `.revylignore`. Rerunning it is safe.
- `revylignore`
  - : Paths the iOS build never reads (`android/`, `qt/`, `tools/`, `docs/`, `data/borders/`,
    `data/test_data/`), left out of the source upload, which `revyl build` caps at 500 MB.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-organicmaps.json`, `screens-organicmaps.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/organicmaps/apply.sh ~/organicmaps
revyl app create --name otel-replay-organicmaps --platform ios --json
# write ~/organicmaps/.revyl/config.yaml: `project: {id: <uuid>}` plus revyl.yaml with your app_id
revyl -C ~/organicmaps build --build-profile replay --platform ios --json
```

`revyl build` uploads the git worktree without submodule contents, so the profile's setup clones
each `3party/` submodule at its pinned commit (depth 1) on the runner, as upstream CI's
`git submodule update --depth 1` does; the `tools/` submodules only regenerate committed data and
are skipped. Setup runs in zsh, where `path` is the `PATH` array, so the loop variable is `dir`.
The Metal toolchain is downloaded if the image lacks it, as in upstream's `ios-check.yaml`. The
Release simulator build signs nothing and took 7 min 36 s on a cold `ios-macos-26-xcode-27.1`
runner. No Linux-side preparation is needed.

## Scenario

`organicmaps-v1`, 26 steps over about 85 s on an iPhone 18 Pro Max (440 × 956 pt):

1. Launch on the world map; decline the system location prompt, then cancel the app's
   "Location services are disabled" alert.
2. Pan the map east with a fling, then back west.
3. Zoom in twice with the map's + button (`run.py` has no double-tap action).
4. Open search, type `Paris`, open the "Paris, Capital" result's place page sheet, drag it up,
   then drag it down, which returns to the results; scroll the results and cancel.
5. Open the menu sheet, Download Maps (empty), the country list, push into Algeria and back,
   scroll the country list, and go back to the map.
6. Open the menu again, Settings, scroll it and go back to the map.

Map tiles come from the bundled `World.mwm` and `WorldCoasts.mwm`; nothing is downloaded. The fling
distance varies between runs, and search ranks results by the viewport, so the result list below
the first row can differ.

## Known gaps

From three runs (`org01`–`org03`, build `45eeb665`):

- The map is a Metal view (`MTKView` drawn by the C++ drape engine), which replay draws as a
  `metal` placeholder: tiles, map labels, and all pan, fling and zoom motion are lost. Bare-map
  frames (about a quarter of the run) classify as `unknown`, and the map half above the place page
  and menu sheets is grey.
- The keyboard is out of process and missing while search is typed.
- The system location prompt is SpringBoard's window and never appears; the tap that declines it
  has no touch-down.
- Sheet detent changes (results collapsing as the place page rises, the place page dragged down
  to the results) skip their intermediate positions for one or two 250 ms samples.
- A fling of the search results trails the video by about 30 pt mid-flight, and the bold match
  spans in result titles draw as regular weight.
- The + zoom tap stalls the main thread for about 0.4 s (one main-thread gap over 1 s per run);
  no SDK hole.

## Compatibility

| Component | Version used |
| - | - |
| Organic Maps | master `389c466c` (2026-12-05) |
| Xcode | 27.1 (Revyl image `ios-macos-26-xcode-27.1`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
- `Sources/Instrumentation/SessionReplay/README.md`
