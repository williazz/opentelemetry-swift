# Pixy

**Pixy** ([mrzmyr/pixy-mood-tracker-app](https://github.com/mrzmyr/pixy-mood-tracker-app), MIT) is
a mood tracker published on the App Store
([Pixy: Mood Tracker & Journal](https://apps.apple.com/us/app/id1605327124), version 1.110.0, Health
& Fitness). It is Expo SDK 57 with continuous native generation (`ios/` is not committed; `expo
prebuild` writes it from `app.config.ts`, `app.json` and config plugins), React Native 0.86 on the
New Architecture, expo-router with react-native-screens sheets, Reanimated 4, react-native-svg charts,
`expo-linear-gradient`, `expo-glass-effect` buttons and a WidgetKit extension. It has no account and
keeps every entry on the device, so the tour needs no server: it logs an entry, loads the app's own
bundled "One year" test data and browses the colour calendar, the timeline, an entry edit and the
statistics.

```mermaid
flowchart LR
  P[pin.json<br/>tag v1.110.0]:::y -->|apply.sh| C[Pixy checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml:<br/>bun install, expo prebuild preview,<br/>pod install, xcodebuild| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-pixy.json| R[run dir]:::y
  R -->|score_run.py --screens screens-pixy.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, release tag `v1.110.0` (the App Store version) and its commit, the
    architecture, the App Store link, the license and the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the [Streamyfin](https://github.com/williazz/opentelemetry-swift/tree/dev/session-replay-eval-streamyfin/Examples/SessionReplayPlayer/eval/apps/streamyfin)
    app's config plugin, `plugins/sessionReplay/withSessionReplay.js`, to `app.json` with the SDK
    revision. At `expo prebuild` the plugin adds the `opentelemetry-swift` package by revision with
    the products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions` and `SessionReplay` to the app target, copies `SessionReplayTelemetry.swift` into it,
    and makes `AppDelegate.swift` call `SessionReplayTelemetry.start()` first in
    `didFinishLaunchingWithOptions`. The setup reads `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`
    (`off` disables), `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and
    `SESSION_REPLAY_TOUCHES` from the environment, then from launch-argument `UserDefaults`, and
    exports logs only. The patch also sets `TRACKING_ENABLED` in `src/constants/config.ts` to
    `false`, so the build never creates an enabled PostHog client: the onboarding's privacy slide
    turns usage analytics on by default, and eval runs must not report to the developer's project.
    Sentry already stays off on simulators (`canReportTelemetry` in `src/lib/telemetry.ts`).
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pin in `<app-dir>` (cloning it the first time), resets tracked files, removes
    untracked ones (ignored ones such as `node_modules` and `.revyl/` stay), applies `sdk.patch`,
    sets the plugin's `sdkRevision` to `<sdk-revision>` (by default `pin.json`'s) and deletes `ios/`
    so the next prebuild regenerates it. Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-pixy.json`
  - : `pixy-v1` for `drive/run.py`: 45 steps, a 12 s launch wait, then 68 s of waits plus action
    time and the 8 s flush wait (about 135 s of video).
- `screens-pixy.json`
  - : Screen anchors for `score_run.py`, read from Revyl screenshots of the app and
    `assets/locales/en.json`.

## Build

```bash
eval/apps/pixy/apply.sh ~/.capy/work/apps/pixy
cd ~/.capy/work/apps/pixy && mkdir -p .revyl   # copy revyl.yaml to .revyl/config.yaml with your app and project ids
revyl build --build-profile replay --platform ios --json
```

Nothing runs on Linux beforehand. On the runner the profile installs bun 1.3.5 (`packageManager`
in `package.json`), runs `bun install --frozen-lockfile`, `expo prebuild --platform ios` with
`EXPO_PUBLIC_APP_VARIANT=preview`, `pod install` and a Release `xcodebuild` for the simulator, which
bundles the JavaScript, so no Metro server is needed. Notes:

- The `preview` variant is the developer's release build with developer tools (bundle id
  `com.devmood.pixymoodtracker.preview`, app name Pixy Preview, scheme `PixyPreview`). It is the
  production app plus Settings > Development, whose Test data screen loads the bundled fixtures and
  whose Feature flags screen sets local overrides. `app.config.ts` refuses to run without a variant.
- Image `ios-macos-26-xcode-26.6`: `AppDelegate` has no scene delegate.
- Signed to run locally (`CODE_SIGN_IDENTITY=-`) rather than `CODE_SIGNING_ALLOWED=NO`, which keeps
  the keychain and the widget extension's app group entitlement.
- The `with-apple-health-icon` plugin warns that the Apple Health icon is missing (Apple's artwork
  can't be redistributed); the build goes on without it.
- No `-sdk iphonesimulator`, only `-destination 'generic/platform=iOS Simulator'`.

The first cloud build succeeded in about 7 minutes. The second one, which adds the PostHog switch,
took about 8.5 minutes.

## Scenario

`pixy-v1` on an iPhone 18 Pro Max (440 × 956 pt, iOS 27.0), from a fresh install:

1. Wait 12 s for the welcome screen. Start, Next three times through the onboarding pages (cross-faded
   pages with a floating cloud), Maybe later on the reminder page, Understood on the privacy page.
2. The empty calendar scrolls to today. Add an entry: very good, sleep quality, Calm, the Friends
   tag, a typed note, save. The First Pixel card, Done; today's pixel turns green.
3. Settings, scroll to Development, Feature flags. Two slow drags (1.5 s each, so the list stops
   where the finger lifts; a fast swipe's momentum varied by about 50 pt between parallel runs and
   missed the row) bring `calendar-timeline` to the middle, set it On, back.
4. Test data, One year, Replace data in the alert: 365 entries ending today. The calendar fills with
   colour; fling it back twice.
5. Filters menu, Timeline: entry cards, newest first. Open today's entry ("Great dinner with
   friends."), its menu, Edit, change the mood, step through to the note and save.
6. Close the day view, Statistics, scroll twice to the reports, Year Report, scroll to Year in
   Pixels.

The fixture shifts its dates so the newest entry lands on today, so entry contents and positions
don't depend on the run date; month names, dates and counts do. The scenario changes nothing outside
the simulator.

## Known gaps

Over runs `pxyb01`, `pxyb02` and `pxyb03` (seed 52417, build `7eaddaec`), V1 pixel difference is
0.046 [0.045, 0.051] in motion and 0.026 [0.024, 0.027] still. The app is mostly light grey and
white, so whole-frame pixel difference stays low even where whole components are missing. Ranked by
screen time times V1 pixel difference:

1. Year Report hero and charts. The `expo-linear-gradient` header (a `CAGradientLayer`) and the
   `react-native-svg` star on it are blank, and so is the Mood Trend line chart. About 8 s per run at
   p50 0.17, the worst screen.
2. Sheet presentation. The logger and day sheets (react-native-screens form sheets) are drawn at
   their final position while they slide up, without the dimmed, scaled calendar behind them.
3. The Replace data alert (`UIAlertController`). It is drawn faint, and the Test data list behind it
   disappears; about 1 s per run at up to 0.87.
4. Calendar flings. The replay grid sits a few rows off during momentum scrolling, cells draw over
   the faded weekday header, and the `expo-glass-effect` buttons are grey discs (the blue + button
   turns grey).
5. Onboarding cross-fades (Reanimated opacity). Mid-fade the replay shows the next page at full
   opacity.
6. Statistics charts. The mood and sleep line charts (`react-native-svg`) are empty cards; the
   circle grids, which are plain views, are drawn.
7. The system keyboard is a grey placeholder, and the note's placeholder text is drawn over the
   typed note.
8. React Native text. Fabric draws `<Text>` in `RCTParagraphComponentView`, which the walker
   doesn't read, as in the Ignite and Streamyfin apps: day numbers, month headers, entry notes, chips
   and labels are missing. Only native navigation titles and alert text survive, so text recall is
   0.0, screen agreement is about 0.07, and the screen-change lag is scored for 4 events per run.

The SDK costs about 2 % of the main thread (10.8 ms per walk) and 70 KB per minute on the wire with
the scheduler trace on. Its largest gap is 0.92 s, and trace_holes finds no SDK holes. No snapshot
carries `inf`.
