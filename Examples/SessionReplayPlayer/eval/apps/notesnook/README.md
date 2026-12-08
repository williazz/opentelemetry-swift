# Notesnook

**Notesnook** ([streetwriters/notesnook](https://github.com/streetwriters/notesnook),
GPL-3.0-or-later) is an end-to-end encrypted notes app published on the App Store
([Notesnook: Private Notes App](https://apps.apple.com/us/app/notesnook-private-notes-app/id1544027013),
3.4.18). Its iOS app, `apps/mobile` in an npm monorepo with its own task runner, is React Native
0.82.1 with Hermes and the New Architecture (Fabric, bridgeless), CocoaPods and an Objective-C++
`AppDelegate` with no scene delegate. The note editor is a WKWebView: the Tiptap editor in
`packages/editor-mobile`, built into `build.bundle` and shipped as an app resource. It needs no
account: the auth screen's **Use offline** button and the Offline mode dialog lead to the app with
local notes only (`components/auth/header.tsx`, `skipAndGoToApp`). The app has no bundled content, so
the scenario writes its own notes on the device.

```mermaid
flowchart LR
  P[pin.json<br/>tag 3.4.18-android]:::y -->|apply.sh| C[Notesnook checkout + sdk.patch<br/>+ .revylignore]:::b
  C -->|revyl build, revyl.yaml:<br/>npm ci, bootstrap, task-runner build,<br/>pod install, xcodebuild| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-notesnook.json| R[run dir]:::y
  R -->|score_run.py --screens screens-notesnook.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository and the mobile release tag `3.4.18-android` (`bb69d390`; the mobile app's tags
    carry the `-android` suffix for both platforms, and `ios/build-configs` says 3.4.18, build 2202),
    the architecture, the App Store link, the license and the SDK revision.
- `sdk.patch`
  - : `git diff` against the pinned commit. In `apps/mobile/ios/Notesnook.xcodeproj/project.pbxproj` it
    adds the `opentelemetry-swift` package by revision with the products `OpenTelemetryApi`,
    `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions` and `SessionReplay` on the
    `Notesnook` target and adds `apps/mobile/ios/Notesnook/ReplayTelemetry.swift`, an `@objc` class
    that `AppDelegate.mm` imports through `Notesnook-Swift.h` and starts first in
    `didFinishLaunchingWithOptions`. `ReplayTelemetry` reads `OTEL_EXPORTER_OTLP_ENDPOINT`,
    `SESSION_REPLAY` (`off` disables), `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and
    `SESSION_REPLAY_TOUCHES` from the environment, then from launch-argument `UserDefaults`, like
    `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`. It exports logs only.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pin in `<app-dir>` (cloning it the first time), resets tracked files, removes
    untracked ones (ignored ones such as `node_modules` and `.revyl/` stay), applies `sdk.patch`, points
    the package at `<sdk-revision>`, by default `pin.json`'s, and copies `revylignore` to
    `.revylignore`. Rerunning it is safe.
- `revylignore`
  - : The web, desktop and other apps, docs, extensions, fastlane, the mobile end-to-end tests and the
    committed prebuilt xcframeworks and Android AARs (about 850 MB), left out of the source upload.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-notesnook.json`
  - : `notesnook-v1` for `drive/run.py`: 30 steps, about 83 s after the 12 s launch wait with the
    flush wait, 29 touch steps.
- `screens-notesnook.json`
  - : Screen anchors for `score_run.py`, from `packages/intl/locale/en.po` and the typed notes.

## Build

```bash
eval/apps/notesnook/apply.sh ~/.capy/work/apps/notesnook
cd ~/.capy/work/apps/notesnook && revyl init -y --force   # repo root; then replace build: with revyl.yaml's, set app_id
revyl build --build-profile replay --platform ios --json
```

The Revyl project root is the monorepo root, because the app imports sibling packages
(`@notesnook/core`, `@notesnook/editor`, `@notesnook/editor-mobile` and others) and ships the editor's
web bundle from `packages/editor-mobile/build.bundle`. Nothing runs on Linux beforehand. The setup
mirrors upstream's `.github/workflows/ios.preview.build.yml`: the root `npm ci --ignore-scripts`, the
monorepo bootstrap for the mobile scope (each package's `npm install` and `patch-package`), the task
runner's build of every package the app imports (it builds the Tiptap bundle), then `pod install`;
`xcodebuild` builds Release for the simulator, which bundles the JavaScript into the app, so no Metro
server is needed. The bootstrap logs `npm rebuild esbuild` failures (`Unknown system error -88`) from
parallel rebuilds of the same binary; every package still bootstraps and builds.

`NN_PREBUILT_THIRD_PARTY=0` builds the third-party pods (Reanimated, Screens, quick-sqlite and others)
from source instead of the committed xcframeworks, which `.revylignore` leaves out; React Native core
still comes from its official prebuilt artifacts. `.revylignore` keeps the rest of
`apps/mobile/android`: `react-native.config.js` reads `android/prebuilt-libraries.json`, and without
it the config fails to load, autolinking links `react-native-vector-icons` on iOS and the fonts are
copied twice (`Multiple commands produce ... EvilIcons.ttf`). It also keeps `apps/mobile/e2e/test.ids.js`,
which the app imports for its test IDs. The build is ad hoc signed (`CODE_SIGN_IDENTITY=-`); the app
keeps its key in the keychain. The profile pins `ios-macos-26-xcode-26.6`, upstream's own CI Xcode,
because the app has no scene delegate. The third cloud build worked in 4 min 36 s: Revyl app
`otel-replay-notesnook` (`449dde2c-2dd3-4718-8332-97122abb6f7b`), build version
`ce0fb3d2-a185-45b0-a45e-130fe155fbc3`.

## Scenario

`notesnook-v1` waits 12 s on the intro carousel of a fresh install, taps **Get started**, then
**Use offline** on the Create account screen and **I understand** in the Offline mode dialog. On the
empty notes list it creates a note from **Create a new note**, types the title "Grocery list" and a
body line in the editor web view, and backs out; it creates a second note with the new-note button,
types "Lisbon trip" and a 28-line body, hides the keyboard and scrolls the note down and up. It then
opens the side menu, switches to the Notebooks tab and adds a local notebook "Travel" through the New
notebook dialog. Through the gear's sheet it opens Settings, scrolls it once and backs out to the side
menu, switches to the Home tab and turns on the dark theme (`react-native-theme-switch-animation`),
closes the side menu, searches for "plumber" (one result, highlighted) and backs out to the notes
list. Coordinates are points on the iPhone 18 Pro Max (440 × 956), iOS 27.0.

Settings come before the Home tab because the "Notebook added" toast takes the bottom tab bar's
taps for about 5 s. Everything stays on the device; nothing is synchronised and no account is made.

## Known gaps

Measured on n=3 runs of build `ce0fb3d2` (`nnk01` to `nnk03`, seed 1544027, three in parallel): V1
viewer pixel diff 0.045 in motion and 0.017 still, 29 of 29 touches matched, text recall p50 0, screen
agreement 0.06, 0 SDK holes, main-thread share 0.35 %.

- **React Native text and icon glyphs are missing.** Fabric draws `<Text>` in
  `RCTParagraphComponentView`, which the walker doesn't read, as in the [Ignite](../ignite/README.md),
  BlueWallet and Joplin apps, and Notesnook's icons are `react-native-vector-icons` glyphs in `<Text>`.
  The intro, auth screen, dialogs, notes list, side menu and settings replay as backgrounds, switches
  and a few shapes; Settings replays almost blank. Only `TextInput` text (the notebook title, the
  search field) is captured, so text recall is 0 and screen identity on the replay side is almost
  always `unknown`.
- **The note editor is a WKWebView** (Tiptap, `packages/editor-mobile`) and replays as one `web`
  placeholder over the whole screen, including the editor's header and formatting toolbar, which are
  part of the web page. Typing both notes and scrolling the long note have no replay motion; the
  typing steps score pixel diff about 0.25.
- **Leaving the editor** (the back button) keeps the full-screen `web` placeholder and the keyboard
  accessory bar on top while the video slides the editor out over the notes list.
- **The dark-theme switch** (`react-native-theme-switch-animation`) lays a snapshot `UIImageView`
  over the window and reveals the new theme through an animated circular layer mask. The replay draws
  the snapshot blurred and unmasked for about 0.8 s, then jumps to the dark screen; pixel diff reaches
  0.96 in those frames.
- Every screen reports `scr` `UIViewController`.
- The keyboard is out of process and appears as a `keyboard` placeholder.
