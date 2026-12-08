# NMF.earth

**NMF.earth** ([NMF-earth/nmf-app](https://github.com/NMF-earth/nmf-app), GPL-3.0) is a carbon
footprint tracker published on the App Store
([NMF.earth carbon footprint](https://apps.apple.com/us/app/nmf-earth-carbon-footprint/id1494561829),
version 0.11.0). It is the eval's health/lifestyle Expo app: Expo SDK 54 with continuous native
generation (`ios/` is not committed; `expo prebuild` writes it from `app.config.js` and config
plugins), React Native 0.81 on the New Architecture with Hermes, React Navigation (native stack and
the native bottom tabs), `react-native-svg` donut charts, `@react-native-community/slider` pickers
and `@native-html/render` articles. Everything is local: emissions, budgets and articles are bundled
or stored on the device, so the app shows real content with no account and the scenario touches no
server.

```mermaid
flowchart LR
  P[pin.json<br/>tag v0.11.0]:::y -->|apply.sh| C[NMF.earth checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml:<br/>yarn install, expo prebuild,<br/>pod install, xcodebuild| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-nmfearth.json| R[run dir]:::y
  R -->|score_run.py --screens screens-nmfearth.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, release tag `v0.11.0` (the App Store version) and its commit, the
    architecture, the App Store link, the license and the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the [Streamyfin](../streamyfin/README.md)
    app's config plugin, `plugins/sessionReplay/withSessionReplay.js`, to `app.config.js` with the
    SDK revision. At `expo prebuild` the plugin adds the `opentelemetry-swift` package by revision
    with the products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions` and `SessionReplay` to the `NMFearth` target, copies `SessionReplayTelemetry.swift`
    (service name `nmfearth`) into the app target, and makes `AppDelegate.swift` call
    `SessionReplayTelemetry.start()` first in `didFinishLaunchingWithOptions`. The setup reads
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY` (`off` disables), `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the environment, then from
    launch-argument `UserDefaults`. It exports logs only. The patch also sets `enabled: false` on
    the app's two `Sentry.init` calls: the first has a hard-coded DSN with Sentry's own mobile
    session replay, which would otherwise send the eval's sessions to the app's Sentry project.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pin in `<app-dir>` (cloning it the first time), resets tracked files, removes
    untracked ones (ignored ones such as `node_modules` and `.revyl/` stay), applies `sdk.patch`,
    sets the plugin's `sdkRevision` to `<sdk-revision>` (by default `pin.json`'s) and deletes
    `ios/` so the next prebuild regenerates it. Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-nmfearth.json`
  - : `nmfearth-v1` for `drive/run.py`: 36 steps, 82 s of waits after the 12 s launch wait plus
    action time and the 8 s flush wait (about 130 s of video).
- `screens-nmfearth.json`
  - : Screen anchors for `score_run.py`, read from Revyl screenshots of the app.

## Build

```bash
eval/apps/nmfearth/apply.sh ~/.capy/work/apps/nmfearth
cd ~/.capy/work/apps/nmfearth && mkdir -p .revyl   # copy revyl.yaml to .revyl/config.yaml with your app and project ids
revyl build --build-profile replay --platform ios --json
```

Nothing runs on Linux beforehand. On the runner the profile runs `yarn install --frozen-lockfile`
with yarn 1.22.22 (the lockfile is yarn v1 and the app's `preinstall` refuses npm), `expo prebuild
--platform ios`, `pod install` and a Release `xcodebuild` for the simulator, which bundles the
JavaScript, so no Metro server is needed. Notes:

- Image `ios-macos-26-xcode-26.6`. Expo 54's `AppDelegate` has no scene delegate, which apps linked
  against the iOS 27 SDK need at runtime.
- Signed to run locally (`CODE_SIGN_IDENTITY=-`) rather than `CODE_SIGNING_ALLOWED=NO`.
- Sentry's upload build phase runs with `SENTRY_DISABLE_AUTO_UPLOAD=true`, so the build uploads
  nothing.
- No `-sdk iphonesimulator`, only `-destination 'generic/platform=iOS Simulator'`.

The first cloud build succeeded in about 5.5 minutes.

## Scenario

`nmfearth-v1` on an iPhone 18 Pro Max (440 × 956 pt, iOS 27.0), from a fresh install:

1. Wait 12 s for the welcome screen and tap I agree; the empty Emissions screen shows.
2. Add my first emission: Meal, Vegetarian, drag the quantity slider to 12 meals, Add.
3. Add tab: Transport, Car, drag the distance slider to about 700 km, Name this emission, type
   `Road trip to Lyon`, close the keyboard, open the Methodology sheet (an HTML article), scroll it
   and close it, Add.
4. Budget tab: the monthly donut (over 100 %, orange), scroll to the yearly donut, Set monthly
   budget, drag its slider, Save, scroll back up to the monthly donut (now green, about 27 %).
5. Emissions tab: December 2026, the road trip's detail, toggle Mitigation, back.
6. Settings tab: FAQ, expand two answers, back; About, scroll.

The Act tab (tips and articles) is registered only in development builds (`__DEV__`), so the
published app and this Release build have none; the Methodology sheet is the scenario's article.
Data stays on the simulator, which Revyl discards after the session.

## Known gaps

Ranked by screen time times V1 pixel difference over runs `nmf01`, `nmf02` and `nmf03` (seed
49673). The native parts (tab bar, navigation bar titles, back buttons, switches, the formSheet
card, the keyboard placeholder and the bundled PNG illustrations) replay; what React Native draws
itself does not:

1. React Native text. Fabric draws `<Text>` in `RCTParagraphComponentView`, which the walker does
   not read, as in the [Ignite](../ignite/README.md) and Streamyfin apps: every heading, label,
   number, FAQ answer, the About copy and the Methodology article (`@native-html/render` renders
   to `<Text>`) are missing. Only `TextInput` values and native navigation titles survive. Text
   recall is 0.18 and screen agreement under 0.05; About (text only, 16 to 21 s per run, pixel
   difference p50 0.09) costs the most.
2. `react-native-svg` charts. The monthly and yearly donut rings on Budget (about 17 s per run,
   p50 0.05) are not drawn, nor the cards around them.
3. Bordered React Native views. Views with only a border (FAQ accordion cards, budget cards) are
   missing, and filled ones (category rows) lose their border.
4. Icon fonts. `@expo/vector-icons` glyphs (category icons, chevrons, list row icons) are text and
   go with 1.
5. Slider thumb. `@react-native-community/slider`'s pill thumb (a `UISlider` thumb image) replays
   as a small square.
