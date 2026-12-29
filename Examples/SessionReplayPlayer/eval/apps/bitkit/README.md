# Bitkit Wallet

**Bitkit Wallet**, a SwiftUI banking and finance app in the replay-fidelity eval, is Synonym's
self-custodial bitcoin and Lightning wallet ([synonymdev/bitkit-ios](https://github.com/synonymdev/bitkit-ios),
MIT) published on the App Store as [Bitkit Wallet](https://apps.apple.com/us/app/bitkit-wallet/id6502440655).
The App Store build comes from this native Swift repository; the older React Native app
(synonymdev/bitkit) is the previous generation. It is text-heavy on dark backgrounds with large
display type and coloured accent words, 3D-rendered onboarding art, a paged onboarding carousel,
custom bottom sheets, a QR code, a custom number pad and a slide-in drawer menu. It needs no
account: the tour creates a new wallet whose keys stay on the device.

```mermaid
flowchart LR
  P[pin.json] --> A[apply.sh]
  S[sdk.patch] --> A
  A --> C[Bitkit checkout + SDK]
  C -->|revyl build, profile from revyl.yaml| B[simulator .app]
  B -->|drive/run.py + scenario-bitkit.json| R[run dir]
  R -->|score_run.py + screens-bitkit.json| E[eval/summary.json]
```

## Files

- `pin.json`
  - : The app repository, the App Store release tag `v3.1.1` and its commit, the App Store URL, the
    license, the architecture, and the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by revision
    (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions`, `SessionReplay`) to the `Bitkit` app target, the resolved pins in
    `Package.resolved`, and `Bitkit/ReplayTelemetry.swift`, started first in
    `AppDelegate.application(_:didFinishLaunchingWithOptions:)`, configured like
    `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`: `OTEL_EXPORTER_OTLP_ENDPOINT`,
    `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and
    `SESSION_REPLAY_TOUCHES` come from the environment, then launch-argument `UserDefaults`.
    Bitkit has its own `SessionManager`, so the SDK's is spelled `Sessions.SessionManager`.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Clones the app at the pin (or reuses `<app-dir>`), resets the files the patch touches,
    applies it, sets the SDK revision in `project.pbxproj` and `Package.resolved`, and writes the
    team prefix into the keychain access groups of `Bitkit/Bitkit.entitlements` (see Build).
    Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-bitkit.json`, `screens-bitkit.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/bitkit/apply.sh ~/bitkit
revyl app create --name otel-replay-bitkit --platform ios --json
# copy revyl.yaml to ~/bitkit/.revyl/config.yaml and fill in project.id and app_id
revyl -C ~/bitkit build --build-profile replay --platform ios --json
```

The profile builds the **Debug** configuration, which Bitkit runs on bitcoin **regtest** against
Synonym's public staging services (Electrum `electrs.bitkit.stag0.blocktank.to`, Blocktank,
exchange rates); Release would run on mainnet. Regtest needs no secret: the Breez API key in
`Secrets.xcconfig.template` is only for Spark on mainnet. Swift is optimized (`-O`) and the debug
dylib split is off, so the app and SDK costs are measured on optimized code in one executable.

The wallet stores its seed in the keychain under the access group `KYH47R284B.to.bitkit.regtest`,
which `Env.keychainGroup` hard-codes. The app is signed to run locally (`CODE_SIGN_IDENTITY=-`),
which has no team, so `$(AppIdentifierPrefix)` in the entitlements would expand empty and no
longer match that group; `apply.sh` writes the prefix out. The build without it was not tried. Xcode 26.6 is the image; the build takes
about 13 minutes cold.

## Scenario

`bitkit-v1`, 39 steps over 90 s of waits (about 150 s on a device with command latency) on an
iPhone 18 Pro Max (440 × 956 pt): a launch wait, 1 typed address, 27 taps and 10 swipes.

1. Wait 12 s for launch. If **Update Available** appears, tap only [Cancel](https://github.com/synonymdev/bitkit-ios/blob/accbdd6f7c68fe16fe503f404b5c7a9d30bf5a63/Bitkit/Views/Sheets/AppUpdateSheet.swift#L14-L40) (`AppUpdateSheetCancel`). Verify the terms of use, scroll them, then tap **Continue** by label. A missing or ambiguous button stops the tour rather than opening the App Store.
2. Get Started, then swipe the four onboarding slides to "Your keys, your coins".
3. New Wallet: "Setting up your wallet" counts to 100 % and home opens; the New: USDT sheet
   appears two seconds later and is declined.
4. Swipe the balance to hide it ("Wallet Balance Hidden" toast).
5. Open Receive: the QR code, Show Details (the regtest address), back to the QR, Edit, then the
   amount pad: type 2, 1, 000 (21 000 sats) and switch the unit to USD. Swipe the sheet down.
6. Open Send: deny the camera prompt (a system alert), Enter Manually, type a fixed regtest
   address (`bcrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kygt080`); with no balance the app shows
   "Insufficient Savings" and never reaches its own amount screen. Go back and swipe the sheet
   down.
7. Open the drawer, Activity ("No activity yet"), the Sent tab; the drawer again, Settings,
   Local currency, scroll the currency list, back, the Advanced tab, Address Type, back, back home.

Nothing is funded, sent or received, and no Lightning channel is opened. The wallet's address,
node id and the USD value (staging exchange rates) differ between runs.

## Known gaps

Measured on three runs at SDK `c614f6f2` (`btk01`–`btk03`, seed 49673): v1 pixel diff 0.086 in
motion and 0.104 still (median), edge SSIM 0.82, text recall 0.95, all 38 steps landed in each.

- **The terms text is not clipped by its scroll view.** After the scroll, the terms run past the
  view's fade mask over the Terms of Use and Privacy Policy rows and the Continue button; the
  terms screen holds a still pixel diff of about 0.23 for its first 14 s.
- **The Receive QR code is blurred.** It is drawn from a downscaled image resource, so its
  modules smear (pixel diff about 0.35 on that sheet).
- **Bitkit's `BlurView` replays as an opaque light-grey material.** It is a
  `UIVisualEffectView` (`systemChromeMaterialLight`) whose backdrop filters, except the Gaussian
  blur, the app strips at runtime, so over black it shows black. Replay draws the material: the
  Activity and Settings headers turn light grey, as do the secondary buttons (Restore, Advanced
  Setup) and the "Wallet Balance Hidden" toast.
- **Accent words in display text draw white.** "Send bitcoin", "Terms of use", "your coins" and
  the other coloured halves of the headlines lose their colour; the bottom Send / Receive bar and
  the Edit / Copy / Share buttons lose their capsule fills.
- The Send sheet's Enter Manually page draws its title and address field as grey bars at the
  medium-detent position while the video shows the sheet expanded.
- The headlines' custom font falls back to Inter in the viewer, so they wrap differently.
- The keyboard and the camera permission alert are out of process, as expected: the keyboard
  draws as a placeholder and the alert not at all.
- Video OCR rarely reads the Receive screen past its QR code and the drawer's white-on-red menu,
  so those frames classify as unknown on the video side; screen agreement is 0.61.

## Compatibility

| Component | Version used |
| - | - |
| Bitkit | `v3.1.1`, `accbdd6f` (App Store 3.1.1) |
| Xcode | 26.6 (Revyl image `ios-macos-26-xcode-26.6`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |
| Network | regtest, Synonym staging (`*.stag0.blocktank.to`) |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
- [`../amperfy/README.md`](../amperfy/README.md), whose `ReplayTelemetry` this app reuses
