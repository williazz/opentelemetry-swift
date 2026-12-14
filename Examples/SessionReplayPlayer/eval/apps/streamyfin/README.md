# Streamyfin

**Streamyfin** ([streamyfin/streamyfin](https://github.com/streamyfin/streamyfin), MPL-2.0) is a
Jellyfin client published on the App Store
([Streamyfin](https://apps.apple.com/us/app/streamyfin/id6593660679), version 0.55.2). It is the
eval's Expo app: Expo SDK 57 with continuous native generation (`ios/` is not committed; `expo
prebuild` writes it from `app.json` and config plugins), React Native (`react-native-tvos` 0.86) on
the New Architecture, expo-router, NativeWind, Reanimated, `expo-image`, local Expo modules (a
native hero carousel and glass poster views) and an MPV-based video player. It signs in to
Jellyfin's public stable demo server (`https://demo.jellyfin.org/stable`, user `demo`, empty
password), the same server and content as the [Swiftfin](https://github.com/williazz/opentelemetry-swift/tree/dev/session-replay-eval-swiftfin/Examples/SessionReplayPlayer/eval/apps/swiftfin)
app, so the two compare an Expo client with a SwiftUI one on the same posters and pages.

```mermaid
flowchart LR
  P[pin.json<br/>tag v0.55.2]:::y -->|apply.sh| C[Streamyfin checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml:<br/>bun install, expo prebuild,<br/>pod install, xcodebuild| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-streamyfin.json| R[run dir]:::y
  R -->|score_run.py --screens screens-streamyfin.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, release tag `v0.55.2` (the App Store version) and its commit, the
    architecture, the App Store link, the license and the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds a config plugin,
    `plugins/sessionReplay/withSessionReplay.js` (the [Ignite](../ignite/README.md) app's), to
    `app.json` with the SDK revision. At `expo prebuild` the plugin adds the `opentelemetry-swift`
    package by revision with the products `OpenTelemetryApi`, `OpenTelemetrySdk`,
    `OpenTelemetryProtocolExporterHTTP`, `Sessions` and `SessionReplay` to the `Streamyfin` target,
    copies `SessionReplayTelemetry.swift` into the app target, and makes `AppDelegate.swift` call
    `SessionReplayTelemetry.start()` first in `didFinishLaunchingWithOptions`. The setup reads
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY` (`off` disables), `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the environment, then from
    launch-argument `UserDefaults`, like `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`.
    It exports logs only.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pin in `<app-dir>` (cloning it the first time), resets tracked files, removes
    untracked ones (ignored ones such as `node_modules` and `.revyl/` stay), applies `sdk.patch`,
    sets the plugin's `sdkRevision` to `<sdk-revision>` (by default `pin.json`'s) and deletes
    `ios/` so the next prebuild regenerates it. Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-streamyfin.json`
  - : `streamyfin-v2` for `drive/run.py`: 25 steps, about 115 s of video. Before the session it clears the
    demo account's saved position on Jungle Book (`drive/jellyfin_reset.py`), opens the film from the movies
    grid rather than from home rows other visitors change, and checks that the player clock reads under 0:30.
- `screens-streamyfin.json`
  - : Screen anchors for `score_run.py`, read from Revyl screenshots of the app.

## Build

```bash
eval/apps/streamyfin/apply.sh ~/.capy/work/apps/streamyfin
cd ~/.capy/work/apps/streamyfin && mkdir -p .revyl   # copy revyl.yaml to .revyl/config.yaml with your app and project ids
revyl build --build-profile replay --platform ios --json
```

Nothing runs on Linux beforehand. On the runner the profile installs bun 1.4.2 (the version the
app's CI pins; the image's bun 1.3 cannot read `bun.lock`), runs `bun install --frozen-lockfile`,
`expo prebuild --platform ios` with `EXPO_TV=0` (the phone app; the same source also builds the
tvOS app), `pod install` and a Release `xcodebuild` for the simulator, which bundles the JavaScript,
so no Metro server is needed. Notes:

- Image `ios-macos-26-xcode-26.6`, the Xcode the app's own `build-apps.yml` uses.
- Signed to run locally (`CODE_SIGN_IDENTITY=-`) rather than `CODE_SIGNING_ALLOWED=NO`: the server
  token is saved with `expo-secure-store`, which needs the keychain.
- Sentry's upload build phases skip uploads without `SENTRY_AUTH_TOKEN` (the app's `app.config.ts`
  sets `disableAutoUpload`), so the build uploads nothing.
- No `-sdk iphonesimulator`, only `-destination 'generic/platform=iOS Simulator'`.

The second cloud build succeeded in about 6 minutes (the first failed on the bun version).

## Scenario

`streamyfin-v1` on an iPhone 18 Pro Max (440 × 956 pt, iOS 27.0):

1. Wait 11 s for the connect screen of a fresh install and dismiss the notification permission
   prompt with Don't Allow (if the prompt has not appeared, the tap lands on empty space).
2. Type the demo server URL, Connect (the server takes 4 to 5 s to answer, so the wait is 7 s),
   type `demo` and Log in.
3. The welcome sheet slides up over Home. Turn its crash-report toggle off, so the app sends nothing
   to its Sentry project for the rest of the run, then Done.
4. Swipe the hero carousel twice (a native Expo module), scroll Home and the Suggested Movies row,
   open Dracula from Recently Added in Movies, scroll its detail page down and back up.
5. Tap play and wait 13 s, tap to show the controls and close the player with two taps (a tap
   toggles the controls, so the second one either closes the player or goes back). In manual
   exploration the movie played within 8 s; in the scripted runs the shared server usually left
   the player on its loading spinner for the whole wait.
6. Library tab, the Movies grid, one scroll; Search tab, type `king lear`, open the result.

The scenario changes nothing on the server beyond the playback position it records, like the
Swiftfin scenario. Hero carousel and Continue Watching content follow other visitors of the demo
server, and the server slows down when several sessions use it at once; the waits after connect,
opening the movie, starting playback and opening the library are long for that reason.

## Known gaps

Ranked by screen time times V1 pixel difference over runs `sct01`, `sct02` and `sct03` (seed 7731):

1. React Native text. Fabric draws `<Text>` in `RCTParagraphComponentView`, which the walker does
   not read, as in the [Ignite](../ignite/README.md) app: section headers, card titles, button
   labels, the detail page's title, chips and overview, and the search suggestions are missing or
   grey bars. Only `TextInput` values and the SwiftUI hero carousel's text survive. Detail pages
   (about 24 s of each run, pixel difference p50 0.34) cost the most; the replay names no screen,
   so screen agreement is under 0.1 and the screen-change lag is scored for one event per run.
2. Hero carousel (SwiftUI in a `UIHostingController`, the app's `HeroCarousel` Expo module). The
   backdrop is drawn low-resolution, the paged cards sit half a page off so the next card covers
   half the frame, and the overview runs past its two-line limit. Home is about 17 s per run at
   p50 0.39, with the missing section headers.
3. Video player (MPV on Metal). The video surface is black for the whole playback, and the
   transport buttons (skip 10, play/pause, skip 30) become white rectangles. About 15 s per run;
   p50 is low (0.09) because most of the screen is black either way, with peaks near 0.97.
4. System keyboard. It is a grey `keyboard` placeholder on the connect, login and search screens.
5. Glass bars. The tab bar and the header button capsules (`expo-glass-effect`) are drawn as
   opaque light-grey pills, and their icons and labels are missing.
