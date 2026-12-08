# DuckDuckGo

**`eval/apps/duckduckgo`**, part of the replay-fidelity eval, pins the DuckDuckGo browser for iOS
([duckduckgo/apple-browsers](https://github.com/duckduckgo/apple-browsers), Apache-2.0,
[App Store](https://apps.apple.com/us/app/duckduckgo-optional-duck-ai/id663592361)) and adds the
`SessionReplay` SDK to it, so `drive/run.py` and `score_run.py` can score replay on a UIKit browser
shell with SwiftUI sheets, Lottie animations (new tab logo, Fire button) and `WKWebView` pages. It
needs no account.

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[apple-browsers checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-duckduckgo.json| R[run dir]:::y
  R -->|score_run.py --screens screens-duckduckgo.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, release tag (`7.249.0+ios`, the App Store version) and commit, the
    architecture, the App Store link, the license, and the SDK revision and base.
- `sdk.patch`
  - : `git diff` against the pinned commit, in `iOS/DuckDuckGo-iOS.xcodeproj`: the
    `opentelemetry-swift` package reference (products `OpenTelemetryApi`, `OpenTelemetrySdk`,
    `OpenTelemetryProtocolExporterHTTP`, `Sessions`, `SessionReplay`) on the `DuckDuckGo` target and
    its `Package.resolved` pins; the private `DuckSansFont` package removed, as the root README tells
    external contributors to do (the app falls back to the system font); and a `ReplayTelemetry` enum
    in `iOS/DuckDuckGo/Application/AppLifecycle/AppDelegate.swift`, started first in
    `didFinishLaunching` and configured like `HackerNewsDemo/Telemetry.swift`:
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` come from the environment, then
    launch-argument `UserDefaults`.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Clones the app at the pin (or reuses `<app-dir>`), applies the patch, sets the SDK revision, by
    default `pin.json`'s, and copies `revylignore` to `.revylignore`. Rerunning it is safe.
- `revylignore`
  - : The macOS app, snapshot references, test targets and fastlane, left out of the source upload.
- `revyl.yaml`
  - : The `replay` build profile to copy into the checkout's `.revyl/config.yaml`.
- `scenario-duckduckgo.json`, `screens-duckduckgo.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/duckduckgo/apply.sh ~/.capy/work/apps/duckduckgo
revyl app create --name otel-replay-duckduckgo --platform ios --json
# copy revyl.yaml to ~/.capy/work/apps/duckduckgo/.revyl/config.yaml; fill in project.id
# (revyl init -y writes one) and app_id
revyl -C ~/.capy/work/apps/duckduckgo build --build-profile replay --platform ios --json
```

It builds the `iOS Browser` scheme in its `Release` (App Store) configuration for the simulator on
the `ios-macos-26-xcode-27.1` image; the commit needs Xcode 27.0 or later (`.xcode-version`, checked
by the "Assert Xcode version" phase). The app has a scene delegate, so the Xcode 27 image is fine.
The simulator is passed only as `-destination`. The app keeps state in the keychain and app-group
containers, so it is signed to run locally (`CODE_SIGN_IDENTITY=-`, DuckDuckGo's team and profiles
cleared) rather than left unsigned. The "iOS 18.4+ simulator WebKit workaround" phase exits 1 when
`TARGET_DEVICE_OS_VERSION` is unset, which a generic destination leaves it, so the profile sets it to
the simulator's 27.0; `SKIP_STRINGS=1` skips the phase that regenerates `Localizable.strings`. The
product is `DuckDuckGo.app`. The first cloud build succeeded in 7 minutes
(build version `805ca979-9fc6-4d45-9aca-f847e7f6b3b4`, Revyl app `otel-replay-duckduckgo`).

## Scenario

`duckduckgo-v1`, 20 steps over about 80 s on an iPhone 18 Pro Max (440 × 956 pt): a 12 s launch
wait, 18 taps and swipes and one typed address. Each session is a fresh install. The scenario's
`launch_env` sets `isOnboardingCompleted=true`; Revyl passes it as `-isOnboardingCompleted true`,
which `LaunchOptionsHandler.onboardingStatus` reads from `UserDefaults` in every configuration, so
the app skips onboarding and the contextual Dax dialogs and opens on a new tab with the address field
focused.

1. Type `developer.mozilla.org` into the focused address field and tap the keyboard's go key.
2. On the MDN home page, scroll down and back; open the hero's `CSS` link; scroll the CSS page down
   twice and back up, which collapses and restores the address bar and toolbar.
3. Back to the MDN home page; open the tab switcher, open a new tab, leave its address field.
4. Open the main menu, open Settings, scroll it twice, tap Done.
5. Tap the Fire button and Delete All, which plays the full-screen fire animation and returns to an
   empty new tab.

The pages are MDN rather than Wikipedia, whose December fundraising banner moves every link. The
MDN hero link sits above the page's ad slot. MDN ads and featured articles are live content and
differ between runs. Never open Duck.ai (the chat button beside the address field and beside the
tab switcher's `+`, and the menu's chat rows), Sync, or the subscription rows.

## Known gaps

From three runs of `duckduckgo-v1` (seed 49681) on SDK `c614f6f2` with the V1 viewer `9df897b5`:

- Every `WKWebView` page is a grey `web` placeholder, about 34 % of the run: V1 pixel diff p50 is
  0.70 on the dark MDN home page and 0.08 on the white CSS page, and replay frames of both read
  `unknown`.
- The new tab's Dax logo and wordmark are a Lottie animation (`NewTabPageDaxLogoView`), and replay
  draws each of its shape layers as a rectangle filled with the layer's colour: a blue block and a
  black bar instead of the logo, on every new tab frame (about 31 % of the run, pixel diff 0.20).
- The Fire button's full-screen Lottie fire animation (about 1 s) never appears in replay; the
  confirmation sheet replays a frame from mid-presentation (a circular mask, faded duplicate labels,
  the flame icon as orange blocks) for as long as it is open.
- The SwiftUI address suggestions list draws as empty rows while the recording shows six
  suggestions.
- The tab switcher's page thumbnail is a coarse, scrambled image, and its header controls are faint.
- The Settings sheet's glass Done button has no label.
- The keyboard is a `keyboard` placeholder (out of process).
- One run had one SDK hole: the second walk after launch came 1022 ms late by the SDK's clock.

## Compatibility

| Component | Version used |
| - | - |
| DuckDuckGo for iOS | `7.249.0+ios`, `2e0c5172` |
| Xcode | 27.1 (Revyl image `ios-macos-26-xcode-27.1`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
- `Sources/Instrumentation/SessionReplay/README.md`
