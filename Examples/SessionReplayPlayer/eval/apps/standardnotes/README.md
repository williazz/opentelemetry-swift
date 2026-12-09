# Standard Notes

**Standard Notes** ([standardnotes/app](https://github.com/standardnotes/app), AGPL-3.0) is an
end-to-end encrypted notes app published on the App Store
([Standard Notes](https://apps.apple.com/us/app/standard-notes/id1285392450), 3.203.0). Its iOS app,
`packages/mobile` in a Yarn 3 monorepo, is React Native 0.78 (New Architecture) with an Obj-C++
`AppDelegate` (`RCTAppDelegate`, no `SceneDelegate`). React Native draws only a launch shell: the
whole notes UI is the Standard Notes web app (`packages/web`, React) bundled into the app as
`Web.bundle` and shown in one `react-native-webview` WKWebView. It works offline with no account
(the web app's Help pane: "can be used totally offline without an account"), so the scenario creates
local notes and never signs in.

```mermaid
flowchart LR
  P[pin.json<br/>tag mobile@3.203.0, f64d5a4a]:::y -->|apply.sh| C[Standard Notes checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml:<br/>yarn install, build:web, bundle:web,<br/>pod install, fmt patch, xcodebuild| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-standardnotes.json| R[run dir]:::y
  R -->|score_run.py --screens screens-standardnotes.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, the release tag `@standardnotes/mobile@3.203.0` (commit `f64d5a4a`, the App
    Store version; the release workflow versions the iOS app from `packages/web/package.json`), the
    architecture, the App Store link, the license and the SDK revision.
- `sdk.patch`
  - : Adds `StandardNotes/ReplayTelemetry.swift`, an `@objc` class that reads
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `OTEL_SERVICE_NAME`, `SESSION_REPLAY`,
    `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES`, `SESSION_REPLAY_TOUCHES` and `SESSION_REPLAY_WEB_VIEWS` (`on` turns on `capturesWebViews`; the scenario sets it) from the
    environment, then from launch-argument `UserDefaults`, and starts OTLP logs, sessions and session
    replay; calls `[ReplayTelemetry start]` first in `application:didFinishLaunchingWithOptions:`
    (through `StandardNotes-Swift.h`; the target already has a bridging header); and adds the
    `williazz/opentelemetry-swift` package (products `OpenTelemetryApi`, `OpenTelemetrySdk`,
    `OpenTelemetryProtocolExporterHTTP`, `Sessions`, `SessionReplay`) to the `StandardNotes` target.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pinned commit, applies `sdk.patch` and pins the package to the SDK revision.
    Idempotent.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-standardnotes.json`, `screens-standardnotes.json`
  - : The tour and its screen anchors.

## Build

```bash
eval/apps/standardnotes/apply.sh ~/.capy/work/apps/standardnotes
cd ~/.capy/work/apps/standardnotes && revyl init -y --force   # repo root; then replace build: with revyl.yaml's, set app_id
revyl build --build-profile replay --platform ios --json
```

The Revyl project root is the monorepo root, since the app needs the web app and its workspace
packages. On the runner, `yarn install --immutable` (Yarn 3.2.1, committed in `.yarn/releases`),
`build:web` (snjs and every package the web app imports, then webpack; about 3 min on Linux) and the
mobile workspace's `bundle:web` copy the web app into `packages/mobile/html/Web.bundle`; then
`pod install` and `xcodebuild` build Release for the simulator, which bundles the React Native
JavaScript, so no Metro is needed. The image is `ios-macos-26-xcode-26.6`, because the app has no
`SceneDelegate`. React Native 0.78's `fmt` 11.0.2 pod fails to compile under that image's clang
(`call to consteval function ... is not a constant expression` in `format-inl.h`), so a setup command
sets `FMT_USE_CONSTEVAL` to 0 in `Pods/fmt/include/fmt/base.h` after `pod install`. The build is ad
hoc signed (`CODE_SIGN_IDENTITY=-`), since the app keeps keys in the keychain. The source archive is
about 340 MB without history, under `revyl build`'s limit.

The first working cloud build (attempt 2, about 5 min): Revyl app `otel-replay-standardnotes`
(`aeea8e2a-a9ea-4130-b2b8-f46774e15621`), build version `ec006672-b6e9-43ef-8ab7-e6a99cfdf9e9`.

## Scenario

`standardnotes-v1` waits 12 s for a fresh install, which opens the Account sheet ("You're
offline"); dismisses it and the Language Preferences tip; creates a note by typing a body line and the
title "Groceries"; creates a second, long note (30 lines of "Day N: walked to the harbor ...") titled
"Travel journal", dismisses the keyboard and scrolls it up and down; opens the navigation panel (views
and tags), the Quick settings sheet and switches to the Dark theme; opens Preferences, the pane menu
and the Appearance pane and scrolls it; goes back to Notes, searches "harbor", opens the one result and
scrolls it. About 90 s after the launch wait. Coordinates are points on the iPhone 18 Pro Max
(440 × 956), iOS 27.0. Notes stay on the device; nothing syncs.

## Known gaps

Measured on n=3 runs of build `ec006672` (V1 viewer pixel diff 0.101 in motion, 0.168 still; text
recall 0; screen agreement 0).

- **The whole UI is one WKWebView** and replays as a static `web` placeholder for the entire tour:
  no text, layout, navigation, sheet or scroll motion, so the replay never changes screens and lag
  can't be measured.
- **Theme changes are lost.** After the switch to Dark the app is near-black and the placeholder stays
  light grey, which dominates the still pixel diff.
- **The edit menu loses "Paste".** The native `UIEditMenu` over the web view is captured, but its first
  item's label is never written; Select, Select All and AutoFill are.
- The keyboard is out of process and appears as a `keyboard` placeholder.
- Every screen reports `scr` `UIViewController`.
