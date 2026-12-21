# Ice Cubes

**Ice Cubes**, the SwiftUI-first app in the replay gap eval, is an open-source Mastodon client
([Dimillian/IceCubesApp](https://github.com/Dimillian/IceCubesApp)) built from
`NavigationStack`, sheets, lists and an iOS 26 tab bar. Logged out, it shows mastodon.social's
Trending timeline and needs no account.

```mermaid
flowchart LR
  P[pin.json] --> A[apply.sh]
  S[sdk.patch] --> A
  A --> C[Ice Cubes checkout + SDK]
  C -->|revyl build, profile from revyl.yaml| B[simulator .app]
  B -->|drive/run.py + scenario-icecubes.json| R[run dir]
  R -->|score_run.py + screens-icecubes.json| E[eval/summary.json]
```

## Files

- `pin.json`
  - : The app repository and commit, the architecture, and the SDK revision.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by
    revision (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions`, `SessionReplay`) to the `IceCubesApp` target, adds
    `IceCubesApp/App/Main/SessionReplayTelemetry.swift`, and calls it first in
    `AppDelegate.application(_:didFinishLaunchingWithOptions:)`. The file reads
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the environment, then from
    launch-argument `UserDefaults`, as `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`
    does, so `drive/run.py` works unchanged. The app's own `Telemetry` class (TelemetryDeck) is
    left alone.
- `apply.sh <app-dir> [sdk-revision]`
  - : Clones the app at the pin, resets its tracked files, applies the patch and sets the SDK
    revision in `project.pbxproj`, the only place it lives in the app. Rerunning it is safe.
- `revyl.yaml`
  - : The build profile for the checkout's `.revyl/config.yaml`.
- `scenario-icecubes.json`, `screens-icecubes.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/icecubes/apply.sh ~/icecubes
revyl app create --name otel-replay-icecubes --platform ios --json
# copy revyl.yaml to ~/icecubes/.revyl/config.yaml and fill in project.id and app_id
revyl -C ~/icecubes build --build-profile replay --platform ios --json
```

The pinned commit uses iOS 27.1 SDK APIs (`ToolbarTab.swift`), so the profile selects the
`ios-macos-26-xcode-27.1` image; Revyl's default Xcode 27.0 image fails to compile it. The Release
build signs nothing (`CODE_SIGNING_ALLOWED=NO`) and runs on Revyl's cloud runners in about five
minutes.

## Scenario

`icecubes-v1`, 14 steps over about 70 s on an iPhone 18 Pro Max (440 × 956 pt): a launch wait and
13 taps, swipes and one typed search.

1. Launch. The Add Account sheet opens over the timeline with the notification prompt.
2. Decline notifications, then close the sheet.
3. Scroll the timeline, then tap the Timeline tab to scroll back to the top.
4. Open the first post from its header row, scroll it, and go back.
5. Open the Add Account sheet and type `fosstodon` into its instance search (a read-only lookup).
6. Close the sheet, open the Settings tab and scroll it.
7. Tap the Timeline tab; the app presents the Add Account sheet again.

The timeline is live, so posts differ between runs. The post is opened from the header row's
blank space rather than its body, which may hold a link, a mention or media.

## Known gaps

- Remote images are not drawn: avatars are empty circles, and media and the instance banners
  are blank.
- SF Symbols are mostly lost: the post action bar keeps its counts but not its icons, the
  visibility globe draws as missing glyphs, and the Add Account toolbar button is gone.
- The toolbar title menu (`Trending` / `mastodon.social`) is drawn text the SDK cannot read, so
  replay shows grey bars there.
- The navigation bar's material is not drawn, so scrolled content shows through the post
  screen's title.
- The keyboard and system alerts are other processes' windows and never appear; the tap that
  dismisses the notification prompt has no touch-down to align on.
- Every pushed screen shares one `UIHostingController`, so `scr` names sheets but not screens.
