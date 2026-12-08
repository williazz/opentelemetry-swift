# Leather wallet

**Leather** ([App Store](https://apps.apple.com/us/app/leather-bitcoin-defi-wallet/id6499127775),
version 2.111.0) is a self-custody Bitcoin and Stacks wallet, built from
[`leather-io/mono`](https://github.com/leather-io/mono) `apps/mobile` at the release tag
`@leather.io/mobile-v2.111.0` (`37a97f2`), MIT
([LICENSE](https://github.com/leather-io/mono/blob/37a97f27534c618d20f9e64ce7ab771bd58bf158/LICENSE)).
It is React Native 0.81 on the New Architecture (Fabric) with Expo SDK 54 and Expo Router, in a pnpm
and turbo monorepo. It needs no account: the scenario creates a new wallet on the device (keys stay
in the simulator's keychain), never funds it, and stops the send flow at the amount.

```mermaid
flowchart LR
  P[pin.json<br/>mobile-v2.111.0]:::y -->|apply.sh| G[monorepo checkout<br/>+ .revylignore]:::b
  S[sdk.patch<br/>Expo config plugin,<br/>telemetry off]:::y --> G
  G -->|pnpm build:mobile,<br/>expo prebuild| X[Xcode project<br/>+ opentelemetry-swift package]:::b
  X -->|revyl build, revyl.yaml| B[Revyl build version]:::p
  B -->|drive/run.py<br/>scenario-leather.json| R[run dir]:::p
  R -->|score_run.py<br/>screens-leather.json| E[eval/summary.json]:::p
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
  classDef p fill:#f4cccc,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The repository, release tag and commit, the App Store link and version, the license and the
    opentelemetry-swift revision.
- `sdk.patch`
  - : The app change, against `apps/mobile`: an Expo config plugin in `plugins/sessionReplay/`,
    registered in `app.config.ts` with `sdkRevision`, the revision's only copy; Sentry
    `enabled: false`; LaunchDarkly given a placeholder key and started offline.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Checks out the pinned commit (shallow), resets it, applies `sdk.patch`, sets the revision and
    writes a `.revylignore`. Rerunning it is safe.
- `revyl.yaml`
  - : The build profile for the checkout's `.revyl/config.yaml`; the checkout is the monorepo root.
- `scenario-leather.json`, `screens-leather.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/leather/apply.sh ~/leather
cd ~/leather && revyl init -y      # then put revyl.yaml's profile, with an app id, in .revyl/config.yaml
revyl build --build-profile replay --platform ios --json
```

Setup installs the workspace with the release's pnpm (10.33.0, from `packageManager`), builds the
workspace packages the app imports (`pnpm -w build:mobile`, as the release workflow does), writes an
`.env` with only `EXPO_PUBLIC_NODE_ENV=production` (the App Store build's API hosts) and runs
`expo prebuild`. No secret is needed: the release workflow also builds an unsigned archive.

On `expo prebuild` the plugin adds the fork as a Swift package pinned by revision, links
OpenTelemetryApi, OpenTelemetrySdk, OpenTelemetryProtocolExporterHTTP, Sessions and SessionReplay to
the app target, copies `SessionReplayTelemetry.swift` into it and calls
`SessionReplayTelemetry.start()` first in `didFinishLaunchingWithOptions`. That file reads
`OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
`SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the environment or launch arguments, as
`Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift` does. It exports logs only.

Nothing reaches the developer's telemetry: with no `EXPO_PUBLIC_MIXPANEL_TOKEN` the app uses its own
mocked Mixpanel, the patch turns Sentry off, and LaunchDarkly stays offline (an empty key throws at
launch, so the patch passes a placeholder). Feature flags take their defaults, so swap, buy and sell
entry points that depend on flags are hidden. Prices, fees and app config come from
`api.leather.io`, which needs no key.

The profile builds with Xcode 26.6: Expo 54's `AppDelegate` has no scene delegate. A cloud build
took 5 to 7 min; `SENTRY_DISABLE_AUTO_UPLOAD=true` skips the Sentry upload phase, and
`CODE_SIGN_IDENTITY=-` signs ad hoc so the keychain works.

## Scenario

`leather-v1`, 33 steps, about 86 s after a 12 s launch wait, 32 touch actions (27 taps, 5 swipes):
add an account, create a new wallet, reveal the Secret Key (needed to continue; it is generated per
run, never funded, and Fabric text never reaches the replay logs), skip device security, open the
Receive sheet for Bitcoin and dismiss it, open Send for Bitcoin and type 0.25 on the in-app keypad
(Insufficient funds; no recipient, no review), switch to Activity and back, open Settings, Display,
the Theme sheet and pick Dark, open Networks, go home, switch Collectibles and Tokens, scroll home,
open the Browser tab (a `WKWebView` on leather.io) and scroll it, and return home. Coordinates are in
points on the iPhone 18 Pro Max (440 × 956). The USD value under the amount and the browser page are
live.

## Known gaps

Measured on three runs (`lth01`–`lth03`, build `87b77e48`) against the V1 viewer.

- The replay has no React Native text. Fabric draws `<Text>` in `RCTParagraphComponentView`, which
  the walker doesn't read, so text recall is 0.0, text precision has no replay tokens, and screen
  agreement is 0.0 (the replay side is always `unknown`). The Secret Key words never reach the logs.
- `react-native-svg` drawings are missing: token icons, tab bar and settings icons, and the receive
  QR code (only the raster logo in its centre is drawn). Raster images (`expo-image` onboarding
  art, the lock, the Leather logo) are drawn.
- Card, row and button outlines drawn by `@leather.io/ui` mostly don't appear, so the send keypad
  and the receive address box are blank areas.
- The Browser tab's `WKWebView` is a "web" placeholder; the native address bar below it is drawn.
- Each run has one main-thread walk gap of 1.4 to 1.8 s about 3 s after launch, while the JS bundle
  starts; there are no SDK holes.
- Mostly white and near-black flat screens keep pixel diff low (about 0.03 still) although most of
  the content is missing; read it beside text recall and IoU.
