# Ignite demo app

**Ignite demo** is the boilerplate app that [`ignite-cli`](https://github.com/infinitered/ignite)
generates, with its demo screens: a React Native New Architecture (Fabric) app on Expo with React
Navigation. It is the gap experiment's React Native app. Its login is local and accepts any email, so
it runs with no account and makes no network writes; the podcast tab reads a live RSS feed.

```mermaid
flowchart LR
  P[pin.json<br/>ignite-cli 11.5.0]:::y -->|apply.sh| G[generated app<br/>+ deps/ lockfile]:::b
  S[sdk.patch<br/>Expo config plugin]:::y --> G
  G -->|expo prebuild| X[Xcode project<br/>+ opentelemetry-swift package]:::b
  X -->|revyl build, revyl.yaml| B[Revyl build version]:::p
  B -->|drive/run.py<br/>scenario-ignite.json| R[run dir]:::p
  R -->|score_run.py<br/>screens-ignite.json| E[eval/summary.json]:::p
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
  classDef p fill:#f4cccc,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The generator (`ignite-cli@11.5.0`, built from tag `v11.5.0`, the `commit`), the architecture and
    the opentelemetry-swift revision.
- `deps/package.json`, `deps/package-lock.json`
  - : The generated app's dependencies as `ignite-cli` resolved them for the pilot build. The generator
    pins ranges only, so these make the build repeatable.
- `sdk.patch`
  - : The app change, against the generated app: an Expo config plugin in `plugins/sessionReplay/`,
    registered in `app.json` with `sdkRevision`, the revision's only copy.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Generates the app (once), resets it, copies `deps/`, applies `sdk.patch` and sets the revision.
    Rerunning it is safe.
- `revyl.yaml`
  - : The build profile for the checkout's `.revyl/config.yaml`.
- `scenario-ignite.json`, `scenario-ignite-webview.json`, `screens-ignite.json`
  - : The `drive/run.py` scenarios and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/ignite/apply.sh ~/ignite-demo
cd ~/ignite-demo && revyl init -y      # then put revyl.yaml's profile, with an app id, in .revyl/config.yaml
revyl build --build-profile replay --platform ios --json
```

On `expo prebuild` the plugin adds the fork as a Swift package pinned by revision, links
OpenTelemetryApi, OpenTelemetrySdk, OpenTelemetryProtocolExporterHTTP, Sessions and SessionReplay to
the app target, copies `SessionReplayTelemetry.swift` into it and calls
`SessionReplayTelemetry.start()` first in `didFinishLaunchingWithOptions`. That file reads
`OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
`SESSION_REPLAY_IMAGES`, `SESSION_REPLAY_TOUCHES` and `SESSION_REPLAY_WEB_VIEWS` (`on` sets
`capturesWebViews`) from the environment or launch arguments, as
`Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift` does, so `drive/run.py` works unchanged.
It exports logs only.

The profile builds with Xcode 26.6: Expo 55's `AppDelegate` has no scene delegate. A cloud build
took 3 min 39 s.

## Scenario

`ignite-v1`, 14 steps, about 72 s, 13 touch actions (10 taps, 3 swipes): type an email (keyboard), log in, push to the demo
tabs, scroll the component showroom, open the drawer and jump to a section, close it, switch to the
Community, Podcast and Debug tabs, scroll the episodes, switch to the dark theme and swipe back to the
welcome screen. Coordinates are in points on the iPhone 18 Pro Max (440 × 956). The tab bar has five
tabs since the Web tab was added, so the tab taps sit at x = 132, 220 and 308.

`ignite-webview-v1`, 11 steps, about 64 s: log in, open the Web tab, type "Seagull" into the inline
page's input, tap Append, scroll that page down twice and back up, then hold. The Web tab
(`app/screens/DemoWebScreen.tsx` in `sdk.patch`) holds two `react-native-webview` views: an inline
HTML page (heading, paragraph, input, Append button, a 20-item list) loaded with no base URL, and
https://example.com below it.

`react-native-webview` is pinned to 13.16.1, not the 13.16.0 that `npx expo install` picks for
Expo 55. With `capturesWebViews` on, 13.16.0 crashes (SIGSEGV in `strlen`) as soon as the Web tab
opens: its Fabric wrapper turns a navigation's nil `mainDocumentURL` into `std::string`
(`apple/RNCWebView.mm`, `onShouldStartLoadWithRequest`). 13.16.1 converts nil to an empty string
([react-native-webview#3917](https://github.com/react-native-webview/react-native-webview/pull/3917)).

## Known gaps

- The replay has no React Native text. Fabric draws `<Text>` in `RCTParagraphComponentView`, which
  the walker doesn't read, so text recall is 0.0 and text precision is vacuously 1.0. Only the
  native `UITextField` value arrives.
- Every screen reports `scr` `UIViewController`, and with no text the replay side is always
  `unknown`, so screen agreement is 0.0 whatever the replay shows.
- Tab bar icons and labels and the drawer's chevrons are missing; plain images (logo, artwork,
  episode thumbnails) are drawn.
- On a tab switch the replay can keep the previous tab for about a second, one walk interval.
