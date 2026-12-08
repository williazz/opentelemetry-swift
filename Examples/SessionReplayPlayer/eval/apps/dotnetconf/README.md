# .NET Conf

**.NET Conf** ([App Store](https://apps.apple.com/us/app/id6820239033), source [jfversluis/dotnetconf-app](https://github.com/jfversluis/dotnetconf-app), [MIT](https://github.com/jfversluis/dotnetconf-app/blob/1bb731ea9604e41356213d36eefebd1cb4ac0ef4/LICENSE)), the .NET MAUI architecture in the replay eval, is Gerald Versluis's companion app for .NET Conf 2026: sessions, speakers, a saved schedule and community links, read from Microsoft's public conference feed with no account. MAUI renders its pages as native UIKit views, so replay walks them like any UIKit app. Its patch links a small Swift framework, `ReplayShim`, that starts `SessionReplay`, so `drive/run.py` can drive it unchanged.

```mermaid
flowchart LR
  P[pin.json + sdk.patch + ReplayShim/]:::y -->|apply.sh| C[app checkout]:::b
  C -->|revyl build, profile replay| B[simulator .app]:::b
  B -->|drive/run.py scenario-dotnetconf.json| R[run dir]:::y
  R -->|score_run.py --screens screens-dotnetconf.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository and commit, the App Store version it ships as, the license, the SDK revision and base, and the .NET SDK and workload set from the app's `global.json`.
- `ReplayShim/`
  - : A Swift package with one dynamic library product, `ReplayShim`, that depends on `williazz/opentelemetry-swift` pinned by revision (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions` and `SessionReplay`) and exports one C symbol, `replay_start`, which runs `ReplayTelemetry.start()`. `build-ios.sh` is the runner's build script.
- `sdk.patch`
  - : `git diff` against the pinned commit: the iOS `AppDelegate` calls `replay_start` through `[DllImport("__Internal")]` in `WillFinishLaunching`, and `DotNetConf.App.csproj` references `replay-shim/ReplayShim.xcframework` as a `NativeReference` of kind `Framework` for the iOS target, which links and embeds it.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pinned commit in `<app-dir>`, applies the patch, copies `ReplayShim/` to `<app-dir>/replay-shim` and sets its package revision, the only place the app names it. The revision defaults to `pin.json`'s. Running it again resets the checkout to the same state; it keeps `.revyl/`.
- `revyl.yaml`
  - : The build profile for the checkout's `.revyl/config.yaml`.
- `scenario-dotnetconf.json`, `screens-dotnetconf.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Description

### Build

```bash
./apply.sh ~/dotnetconf
# .revyl/config.yaml in ~/dotnetconf: project id plus revyl.yaml's build block, app_id set
cd ~/dotnetconf && revyl build --build-profile replay --platform ios --json
```

Revyl's iOS images have no .NET SDK. `replay-shim/build-ios.sh` installs the SDK (11.0.100) with `dotnet-install.sh` and the `maui-ios` workload set (11.0.100.1) that the app's `global.json` pins, under `~/.dotnet`, which the profile caches. That workload set is Microsoft.iOS 27.2, which requires Xcode 27.2, so the profile pins `ios-macos-26-xcode-27.2`; the app has a scene delegate, so the Xcode 27 UIScene requirement holds. The script then builds `ReplayShim` with `xcodebuild -destination 'generic/platform=iOS Simulator' ARCHS=arm64`, checks it exports `_replay_start`, wraps it in `ReplayShim.xcframework`, and runs the app's own CI command, `dotnet build -c Release -f net11.0-ios -p:RuntimeIdentifier=iossimulator-arm64`, which signs ad hoc. It fails if the framework is not embedded in the `.app`. A cold build takes about 3 minutes.

The runner's build shell cannot open `/tmp`, where .NET keeps named-mutex files (the CLI's first-run NuGet migration takes one). `build-ios.sh` sets `DOTNET_SANDBOX_APPLICATION_GROUP_ID`, which moves them under `~/Library/Group Containers`, and points `TMPDIR` under `$HOME`.

`ReplayShim.swift` mirrors `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`'s logs, sessions and replay setup and reads the same settings from the environment or launch arguments: `OTEL_EXPORTER_OTLP_ENDPOINT`, `OTEL_SERVICE_NAME`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES`. It exports logs only. It starts in `WillFinishLaunching`, on the main thread before MAUI creates the app and its first scene.

The pinned commit is the source's `main` head on 2026-11-18, the day before App Store version 1.0.4. The repository has no tag for store versions; its only tag, `v0.2.0`, predates the conference, and the csproj still says 0.2.0.

### Scenario

`dotnetconf-v1`, 24 steps, about 80 seconds on a fresh install, no account and no network writes. The `planner-onboarding-completed-v1` launch argument skips the first-run planner (see Known gaps), so the tour opens on Home: scroll Home, the Sessions tab, the Wednesday filter, two list scrolls, open a session, scroll it, back, the Speakers tab, scroll down and back, open the first speaker (Alex Keh), scroll, back, the My Schedule and Community tabs, scroll Community, Home, Settings, scroll it, About, back twice. All 23 actions are touches (9 swipes, 14 taps). It never taps Register, Watch session, the heart, or any external link.

The tap that opens a session follows a list fling, so its step waits 4 seconds for the scroll to settle; a tap during the deceleration only stops the list. Which Wednesday session it opens depends on the fling, so `screens-dotnetconf.json` anchors the session page on its field names.

### Known gaps

The first-run planner's second page is an [Avalonia](https://github.com/AvaloniaUI/Avalonia.Controls.Maui) control drawn with Skia inside the MAUI page, and its content depends on whether the simulator offers on-device AI: with it, a free-text prompt; without it, a shortlist of six preselected sessions, after which Skip setup raises a "Leave without adding?" alert. The scenario skips the planner to stay deterministic, so the eval does not measure that Skia surface.

Home's hero button reads "Ask about the conference" when on-device AI is available and "Browse sessions" otherwise.

Replay sees MAUI's native UIKit views well: in three runs (`dnc01`–`dnc03`, seed 4821) text recall is 1.0 and precision 0.98, screen agreement 0.98, and V1 pixel diff 0.069 in motion and 0.061 still. Its visible gaps:

- A Shell push from Sessions to a session holds the mid-transition frame, both pages and both titles overlapped, for about a second after the video shows the session page.
- The Sessions header fades and collapses as the list scrolls; replay draws the header and search field opaque.
- Speaker photos clipped to circles draw as squares, and the search fields' rounded stroked borders are missing. MAUI draws both on its own `CALayer` (a mask and a stroke layer).
