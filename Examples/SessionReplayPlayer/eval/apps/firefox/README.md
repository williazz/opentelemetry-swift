# Firefox for iOS

**`eval/apps/firefox`**, part of the replay-fidelity eval, pins Firefox for iOS
([mozilla-mobile/firefox-ios](https://github.com/mozilla-mobile/firefox-ios), MPL-2.0,
[App Store](https://apps.apple.com/us/app/firefox-fast-private-browser/id989804926)) and adds the
`SessionReplay` SDK to it, so `drive/run.py` and `score_run.py` can score replay on a large UIKit
browser: a programmatic UIKit shell (URL bar, toolbars, tab tray, menus) around `WKWebView` pages.
It needs no account.

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[firefox-ios checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-firefox.json| R[run dir]:::y
  R -->|score_run.py --screens screens-firefox.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, release tag and commit, the architecture, the App Store link, the
    license, and the SDK revision and base.
- `sdk.patch`
  - : `git diff` against the pinned commit: the `opentelemetry-swift` package reference (products
    `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions`,
    `SessionReplay`) on the `Client` target, its `Package.resolved` pins, and a `ReplayTelemetry`
    enum in `firefox-ios/Client/Application/AppDelegate.swift` that starts replay first in
    `didFinishLaunching`, configured like `HackerNewsDemo/Telemetry.swift`:
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` come from the environment, then
    launch-argument `UserDefaults`.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Clones the app at the pin (or reuses `<app-dir>`), applies the patch and sets the SDK
    revision, by default `pin.json`'s. Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile to copy into the checkout's `.revyl/config.yaml`.
- `scenario-firefox.json`, `screens-firefox.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/firefox/apply.sh ~/firefox
revyl app create --name otel-replay-firefox --platform ios --json
# copy revyl.yaml to ~/firefox/.revyl/config.yaml; add project.id (any UUID) and set app_id
revyl -C ~/firefox build --build-profile replay --platform ios --json
```

The profile runs the build steps of the repository's `bootstrap.sh` as setup commands on the Mac:
`npm ci && npm run build` (webpack builds the `WKWebView` user scripts into
`firefox-ios/Client/Assets/*.js`, which are gitignored and so never uploaded), and fetching
`nimbus-fml.sh` from application-services, pinned to a commit and SHA-256, which the Nimbus build
phase runs to download the `nimbus-fml` tool. The rest of `bootstrap.sh` (SwiftLint install, git
hooks) does not affect the build; without SwiftLint the lint phase only warns.

It builds the `Firefox` scheme in its `Firefox` (App Store release) configuration for the
simulator with `CODE_SIGNING_ALLOWED=NO` on the `ios-macos-26-xcode-27.1` image, which the pinned
commit needs (root README: Xcode 27.1). Pass the simulator only as `-destination`: a global
`-sdk iphonesimulator` also applies to the `ModifiedCopy` macro's host build, which then can't find
SwiftSyntax. The product is `Client.app`. A cloud build took 6 min 42 s.
