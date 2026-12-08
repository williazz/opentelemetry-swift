# Bitwarden Authenticator

**`eval/apps/bwauth`**, part of the replay-fidelity eval, pins Bitwarden Authenticator, a published
App Store 2FA code generator ([App Store](https://apps.apple.com/us/app/bitwarden-authenticator/id6497335175),
[bitwarden/ios](https://github.com/bitwarden/ios), GPL-3.0), and adds the `SessionReplay` SDK to
it. Its screens are SwiftUI views hosted by UIKit coordinators (`UIHostingController`,
`UINavigationController`, a `UITabBarController` with the iOS 26 tab bar), started from a UIKit
`AppDelegate` and `SceneDelegate`. It works fully offline with no account: the scenario adds two
TOTP entries by hand with made-up secrets, so every run starts from the same local data. Codes and
their countdown rings change every second, which is the app's distinctive motion.

```mermaid
flowchart LR
  P[pin.json] --> A[apply.sh]
  S[sdk.patch] --> A
  A --> C[bitwarden/ios checkout + SDK]
  C -->|revyl build, profile from revyl.yaml: XcodeGen, then xcodebuild| B[simulator .app]
  B -->|drive/run.py + scenario-bwauth.json| R[run dir]
  R -->|score_run.py + screens-bwauth.json| E[eval/summary.json]
```

## Files

- `pin.json`
  - : The repository, release tag `v2026.11.0-bwa` (App Store version 2026.11.0) and its commit, the
    architecture, the license with a permalink to it, and the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. The Xcode projects are XcodeGen output that git
    ignores, so the patch edits `project-bwa.yml`: it adds the fork as the package
    `OpenTelemetrySwift`, pinned by revision (products `OpenTelemetryApi`, `OpenTelemetrySdk`,
    `OpenTelemetryProtocolExporterHTTP`, `Sessions`, `SessionReplay`), to the `Authenticator`
    target, and relaxes the app's `SwiftProtobuf` pin from `exactVersion: 1.38.1` to `from: 1.41.0`,
    the floor the SDK's manifest requires. It adds `Authenticator/Application/SessionReplayTelemetry.swift`
    and calls it first in `application(_:didFinishLaunchingWithOptions:)`. It reads
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the environment, then from
    launch-argument `UserDefaults`, as `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`
    does, so `drive/run.py` works unchanged. `SESSION_REPLAY_TRACE` is read by the SDK itself.
    The patch also makes the Release build use `OSLogErrorReporter`, the Debug build's reporter,
    instead of `CrashlyticsErrorReporter`: the public repository's
    `Authenticator/Application/Support/GoogleService-Info.plist` is a placeholder
    (`GOOGLE_APP_ID` is `___________`), so `FirebaseApp.configure()` throws
    `com.firebase.core` and the Release app exits at launch.
- `apply.sh <app-dir> [sdk-revision]`
  - : Clones the app at the pin (blobless), resets tracked files, applies the patch, sets the SDK
    revision in `project-bwa.yml` and copies `revylignore` to `.revylignore`. `.revyl/` and
    `build/` are kept. Rerunning it is safe.
- `revylignore`
  - : The Password Manager, extension, watch and test-harness sources and the snapshot-test
    references, which the Authenticator build never reads, left out of the `revyl build` upload.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-bwauth.json`, `screens-bwauth.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/bwauth/apply.sh ~/bwauth
revyl app create --name otel-replay-bwauth --platform ios --json
# write ~/bwauth/.revyl/config.yaml from revyl.yaml: any UUID as project.id, the app id as app_id
revyl -C ~/bwauth build --build-profile replay --platform ios --json
```

The profile pins `ios-macos-26-xcode-27.0`, the tag's `.xcode-version`; the app has a scene
delegate. Setup installs Mint and `swift-protobuf` from Homebrew, then XcodeGen, SwiftGen and
Sourcery at the `Mintfile`'s versions, and generates `BitwardenKit.xcodeproj` and
`Authenticator.xcodeproj`, as `Scripts/bootstrap.sh` does. The build phases run SwiftGen, Sourcery
and `protoc --swift_out`, so all three must be on `PATH`. `CI=true` skips the "Lint Changes" phase,
as upstream CI does. The app keeps its key in the keychain under its app group, so it is signed to
run locally (`CODE_SIGN_IDENTITY=-`) with Bitwarden's team and profiles cleared, not left unsigned.
A cloud build takes about 10 minutes. The app's Settings shows version 2026.4.0: `project-bwa.yml`'s
`MARKETING_VERSION` is set by Bitwarden's release CI, not in the tag.

## Scenario

`bwauth-v1`, 74–76 s of steps after a 12 s launch wait, on an iPhone 18 Pro Max (iOS 27.0):

1. The three-page welcome tutorial: Continue, Continue, Get started.
2. The empty code list, then `+`. The simulator has no camera, so the app opens "Enter key
   manually" directly. Types `Example Mail` / `JBSWY3DPEHPK3PXP` and adds it; repeats with
   `Demo Forum` / `KRSXG5CTMVRXEZLU`. Both secrets are made up.
3. Dismisses the "Download the Bitwarden app" card (never taps its link) and holds the list for
   10 s while the codes and countdown rings tick.
4. Searches `mail`, closes search, taps the first row (copies the code; a toast shows).
5. Settings: turns on "Show next code", switches Theme to Dark, opens Export, picks `.csv` in the
   format menu and closes Export without exporting, scrolls, and returns to the dark code list.

Editing an entry is reached only from the row's long-press menu, and `drive/run.py` has no
long-press action, so the scenario doesn't edit. Biometrics, sync with the Password Manager and
the camera scanner are never touched.

## Known gaps

From three runs on build `7325725c` (seed 70921, n = 3, medians):

- **The system keyboard draws as a `keyboard` placeholder.** It is out of process. It is up for
  about 15 s of each run (both entries and search), at pixel diff 0.15–0.17 against 0.01–0.04
  elsewhere in light mode.
- **In dark appearance the bottom band stays light.** From the theme switch to the end, about 30 s,
  the replay draws the tab bar region (the bottom 100 pt, full width) light grey with a white
  capsule, while the app draws it dark. That band is most of the dark screens' pixel diff (0.10
  against 0.01 on the same list in light). The search field's magnifier and other template icons
  also keep their light-mode tint.
- **The TOTP countdown ring is not drawn.** `TOTPCountdownTimerView` strokes a SwiftUI `Shape`
  arc (`CircularProgressShape`); replay shows the seconds number, which ticks in step, but no arc.
- **SwiftUI asset icons are missing:** each row's globe, the `+` button's glyph, settings chevrons
  and external-link icons.
- **The theme switch blanks for one walk.** The sample at the switch scores pixel diff 0.94: the
  replay shows a grey, half-styled settings screen for under a second.
- **The floating "Key" label sticks mid-animation.** While the second key is typed, the replay
  draws the label twice over the text and the typed key at placeholder opacity for several seconds;
  the app settles in a fraction of a second.

No snapshot frame carries `inf` (the `CGRect.infinite` defect fixed upstream at 750fb13b doesn't
show in this app). Text recall is 1.0 and screen agreement 0.96–0.97; the TOTP digits change every
30 s, so the screen anchors don't use them.

## Compatibility

| Component | Version used |
| - | - |
| Bitwarden Authenticator | `2026.11.0`, `fb7e33b4` (`v2026.11.0-bwa`) |
| Xcode | 27.0 (Revyl image `ios-macos-26-xcode-27.0`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
- `Sources/Instrumentation/SessionReplay/README.md`
