# Joplin

**Joplin** ([laurent22/joplin](https://github.com/laurent22/joplin), AGPL-3.0-or-later) is a
Markdown note-taking and to-do app published on the App Store
([Joplin](https://apps.apple.com/us/app/joplin/id1315599797), 13.7.8). Its iOS app,
`packages/app-mobile` in a Yarn 4 monorepo, is React Native 0.81.6 with Expo SDK 54 and the New
Architecture (Fabric, bridgeless; `newArchEnabled` is true in `ios/Podfile.properties.json`), with a
Swift `AppDelegate` (`ExpoAppDelegate`) and `SceneDelegate`. The note viewer (rendered Markdown) and
the note editor (CodeMirror 6) are WKWebViews. It is the eval's notes app: text-heavy, fully local
and with no account. On first launch it builds the bundled "Welcome!" notebook from
`packages/lib/welcomeAssets.js` (`WelcomeUtils.install`; `welcome.enabled` defaults to true and is
only turned off in the `dev` environment), so every screen in the scenario has real content.
Synchronisation is optional and never configured.

```mermaid
flowchart LR
  P[pin.json<br/>commit a1ef4330, iOS 13.7.8]:::y -->|apply.sh| C[Joplin checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml:<br/>yarn install + gulp build, pod install, xcodebuild| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-joplin.json| R[run dir]:::y
  R -->|score_run.py --screens screens-joplin.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository and commit `a1ef4330` ("iOS 13.7.8", the App Store version; the release has
    no `ios-v13.7.8` tag), the architecture, the App Store link, the license and the SDK revision.
- `sdk.patch`
  - : `git diff` against the pinned commit. In `packages/app-mobile/ios/Joplin.xcodeproj/project.pbxproj`
    it adds the `opentelemetry-swift` package by revision with the products `OpenTelemetryApi`,
    `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions` and `SessionReplay` on the
    `Joplin` target and adds `packages/app-mobile/ios/ReplayTelemetry.swift`. `AppDelegate.swift`
    calls `ReplayTelemetry.start()` first in `didFinishLaunchingWithOptions`. `ReplayTelemetry` reads
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY` (`off` disables), `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the environment, then from
    launch-argument `UserDefaults`, like `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`. It
    exports logs only.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pin in `<app-dir>` (cloning it the first time), resets tracked files, removes
    untracked ones (ignored ones such as `node_modules` and `.revyl/` stay), applies `sdk.patch` and
    points the package at `<sdk-revision>`, by default `pin.json`'s. Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-joplin.json`
  - : `joplin-v1` for `drive/run.py`: 26 steps, about 97 s with the flush wait, 25 touch steps.
- `screens-joplin.json`
  - : Screen anchors for `score_run.py`, from the welcome notes and the app's UI strings.

## Build

```bash
eval/apps/joplin/apply.sh ~/.capy/work/apps/joplin
cd ~/.capy/work/apps/joplin && revyl init -y --force   # repo root; then replace build: with revyl.yaml's, set app_id
revyl build --build-profile replay --platform ios --json
```

The Revyl project root is the monorepo root, because the iOS app imports sibling workspace packages
(`@joplin/lib`, `@joplin/renderer`, `@joplin/editor` and others). Nothing runs on Linux beforehand
(the same root install works on Linux in about 4 min). On the runner, the root `yarn install` runs
the monorepo's `postinstall` (`gulp build`), which compiles every workspace package and builds the
injected JavaScript bundles for the note viewer and the CodeMirror editor; then `pod install`, and
`xcodebuild` builds Release for the simulator, which bundles the JavaScript into the app, so no Metro
server is needed. The source archive is about 270 MB without history, under `revyl build`'s 500 MB
limit, so no `.revylignore` is needed.

`wasm-pack`, a dependency of `onenote-converter` only (whose build `SKIP_ONENOTE_CONVERTER_BUILD`
skips), fails its binary-download postinstall on the runner. The first setup command turns its build
off with `dependenciesMeta`, which adds three lines to the root entry of `yarn.lock`, so the install
is not immutable. The build is ad hoc signed (`CODE_SIGN_IDENTITY=-`), as for the wave-1 apps that
keep data in the keychain. The profile pins `ios-macos-26-xcode-27.1`; Joplin already has a
`SceneDelegate`, which iOS 27 SDK builds need. The first working cloud build took 7 min 42 s:
Revyl app `otel-replay-joplin` (`22afb30e-ba6d-4701-afa3-b891cca0edde`), build version
`54a64eea-98f6-4547-98fd-9a731770c153`.

## Scenario

`joplin-v1` waits 12 s for the Welcome! notebook of a fresh install, opens "1. Welcome to Joplin!"
(the rendered Markdown viewer) and scrolls it twice, backs out to All notes, opens the side drawer and
the Welcome! notebook, opens the new-item menu and creates a local note: it keeps rendered Markdown
on the first-run banner, types the title "Grocery list", dismisses the location permission alert
(Joplin geotags new notes; `Don't Allow`) and types one body line in the CodeMirror editor. It then
searches for "alarm" (only "4. Tips" matches), opens and scrolls Tips with the search term
highlighted, backs out twice, and opens Configuration and the Markdown settings page through the
drawer, scrolls it and backs out. Coordinates are points on the iPhone 18 Pro Max (440 × 956),
iOS 27.0.

The note stays on the device; nothing is synchronised.

## Known gaps

Measured on n=3 runs of build `54a64eea` (V1 viewer pixel diff 0.094 in motion, 0.024 still; text
recall p50 0; screen agreement 0.10).

- **React Native text and icon glyphs are missing.** Fabric draws `<Text>` in
  `RCTParagraphComponentView`, which the walker doesn't read, as in the [Ignite](../ignite/README.md)
  and BlueWallet apps: note titles in lists, the drawer, the new-item menu, search results, every
  settings row and the nav bar titles and icons are missing. Only `TextInput` text (the note title,
  the search field) and native switches are captured.
- **The note viewer and the note editor are WKWebViews** and replay as a `web` placeholder, about
  half of the tour after launch, so scrolling a note and typing the body have no replay motion.
- **The new-item menu loses its dim scrim and its items** (an empty white card), and the floating
  action button's animation is drawn as large lavender or grey blocks while a note opens.
- **Closing the drawer** shows a stale white panel for a few frames.
- Every screen reports `scr` `UIViewController`.
- The keyboard and the location alert are out of process; the keyboard appears as a `keyboard`
  placeholder and the alert not at all.
