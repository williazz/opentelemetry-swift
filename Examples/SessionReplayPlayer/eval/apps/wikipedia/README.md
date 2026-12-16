# Wikipedia iOS

**`eval/apps/wikipedia`**, part of the replay-fidelity eval, pins the Wikipedia iOS app and adds the
`SessionReplay` SDK to it, so `drive/run.py` and `score_run.py` can score replay on a large
production UIKit app: programmatic and storyboard view controllers, collection-view feeds, SwiftUI
hosting screens and a `WKWebView` article.

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[Wikipedia checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-wikipedia.json| R[run dir]:::y
  R -->|score_run.py --screens screens-wikipedia.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, release tag and commit, the architecture, and the default SDK revision.
- `sdk.patch`
  - : `git diff` against the pinned commit: the `opentelemetry-swift` package reference (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions`, `SessionReplay`) on the `Wikipedia` target, its `Package.resolved` pins, and a `ReplayTelemetry` enum in `AppDelegate.swift` that starts replay in `didFinishLaunching`, configured like `HackerNewsDemo/Telemetry.swift`: `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` come from the environment, then launch-argument `UserDefaults`.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Clones the app at the pin (or reuses `<app-dir>`), applies the patch and sets the SDK revision, by default `pin.json`'s. The package reference holds the revision; the script rewrites the lockfile pin to match. Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile to copy into the checkout's `.revyl/config.yaml`.
- `scenario-wikipedia.json`
  - : `wikipedia-v1` for `drive/run.py`: 14 steps, about 62 s, 13 touch steps.
- `screens-wikipedia.json`
  - : Screen anchors for `score_run.py`.

## Description

### Build

```bash
./apply.sh ~/wikipedia-ios
cd ~/wikipedia-ios && mkdir -p .revyl   # write .revyl/config.yaml from revyl.yaml, with your app_id
revyl build --build-profile replay --platform ios --json
```

The build needs Revyl's `ios-macos-26-xcode-27.1` image: the app calls
`UITraitCollection.verticalBarEdge`, which the default Xcode 27.0 image lacks. Derived data goes to
`$HOME`, outside the checkout, because the app's SwiftLint build phase lints every Swift file under
the checkout, package checkouts included, and fails on them. Pilot Release builds took 4 min 15 s and 2 min 51 s on
cloud runners.

### Scenario

The app runs logged out. Each session is a fresh install, so the scenario starts in onboarding:
welcome, Data & Privacy and languages (next), then topics (Skip). It then scrolls the Explore feed,
opens the Search tab, types `Ada Lovelace` on the keyboard, opens the first result, scrolls the
article down and back up so the navigation bar returns, goes back to the results, cancels the search
and returns to Home. Coordinates are points on the iPhone 18 Pro Max (440×956).

The scenario's `launch_env` sets `year-in-review-feature-announcement-2026` to `<74727565>`, the
JSON `true` as plist data, so the app treats its Year in Review announcement as already seen.
Otherwise, in December, that full-screen modal covers the first article, and its close button sits
where the article's back button is when the modal does not show.

### Known gaps

- The article body is a `WKWebView`, which replay draws as a `web` placeholder: article text recall is about 0.01, and replay frames of the article classify as `unknown`.
- The keyboard is out of process and appears as a `keyboard` placeholder.
- A push into the article has no intermediate replay frame; replay shows the results list until the article's first walk.
- The SwiftUI onboarding pages (`WMFAppOnboardingHostingController`) overlay the previous page's text and image on the current one, so the `languages` page mostly classifies as `privacy`. The glass next and Skip buttons are missing.
- Search-result thumbnails draw as empty squares; Explore card backgrounds and the scroll-edge blur are missing.
- Explore, search results and article text are live content, which can change between runs.

## Compatibility

| Component | Version used |
| - | - |
| Wikipedia iOS | `releases/2026.12.02`, `18391d6f` |
| Xcode | 27.1 (Revyl image `ios-macos-26-xcode-27.1`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
- `Sources/Instrumentation/SessionReplay/README.md`
