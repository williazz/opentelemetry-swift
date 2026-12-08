# Firefox for iOS

**`eval/apps/firefox`**, part of the replay-fidelity eval, pins Firefox for iOS
([mozilla-mobile/firefox-ios](https://github.com/mozilla-mobile/firefox-ios), MPL-2.0,
[App Store](https://apps.apple.com/us/app/firefox-fast-private-browser/id989804926)) and adds the
`SessionReplay` SDK to it, so `drive/run.py` and `score_run.py` can score replay on a large UIKit
browser: a programmatic UIKit shell (URL bar, toolbars, tab tray, menus) around `WKWebView` pages.
It needs no account.

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[firefox-ios checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-firefox.json| R[run dir]:::y
  R -->|score_run.py --screens screens-firefox.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, release tag and commit, the architecture, the App Store link, the
    license, and the SDK revision and base.
- `sdk.patch`
  - : `git diff` against the pinned commit: the `opentelemetry-swift` package reference (products
    `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions`,
    `SessionReplay`) on the `Client` target, its `Package.resolved` pins, and a `ReplayTelemetry`
    enum in `firefox-ios/Client/Application/AppDelegate.swift` that starts replay first in
    `didFinishLaunching`, configured like `HackerNewsDemo/Telemetry.swift`:
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES`, `SESSION_REPLAY_TOUCHES` and `SESSION_REPLAY_WEB_VIEWS` (`on` sets
    `capturesWebViews`) come from the environment, then
    launch-argument `UserDefaults`.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Clones the app at the pin (or reuses `<app-dir>`), applies the patch and sets the SDK
    revision, by default `pin.json`'s. Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile to copy into the checkout's `.revyl/config.yaml`.
- `scenario-firefox.json`, `screens-firefox.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/firefox/apply.sh ~/firefox
revyl app create --name otel-replay-firefox --platform ios --json
# copy revyl.yaml to ~/firefox/.revyl/config.yaml; add project.id (any UUID) and set app_id
revyl -C ~/firefox build --build-profile replay --platform ios --json
```

The profile runs the build steps of the repository's `bootstrap.sh` as setup commands on the Mac:
`npm ci && npm run build` (webpack builds the `WKWebView` user scripts into
`firefox-ios/Client/Assets/*.js`, which are gitignored and so never uploaded), and fetching
`nimbus-fml.sh` from application-services, pinned to a commit and SHA-256, which the Nimbus build
phase runs to download the `nimbus-fml` tool. The rest of `bootstrap.sh` (SwiftLint install, git
hooks) does not affect the build; without SwiftLint the lint phase only warns.

It builds the `Firefox` scheme in its `Firefox` (App Store release) configuration for the
simulator with `CODE_SIGNING_ALLOWED=NO` on the `ios-macos-26-xcode-27.1` image, which the pinned
commit needs (root README: Xcode 27.1). Pass the simulator only as `-destination`: a global
`-sdk iphonesimulator` also applies to the `ModifiedCopy` macro's host build, which then can't find
SwiftSyntax. The `Firefox` configuration's Strip Symbols phase strips the prebuilt, vendor-signed
`Glean` and `Sentry` frameworks, which invalidates their signatures; with signing off nothing
re-signs them and the app dies at launch, so the profile re-signs every embedded framework ad hoc
and verifies them. The product is `Client.app`. Cloud builds took 5 to 7 minutes.

## Scenario

`firefox-v1`, 18 steps over about 75 s on an iPhone 18 Pro Max (440 × 956 pt): a launch wait,
14 taps and swipes and one typed address. Each session is a fresh install. The scenario's
`launch_env` sets Firefox's own intro-seen pref, `profile.IntroViewControllerSeen`, to the plist
integer 1; Revyl passes launch settings as `-key value` arguments, which the app-group
`UserDefaults` the pref lives in also reads, so the app opens on its homepage. (The UI-test launch
arguments, such as `FIREFOX_SKIP_INTRO`, need `FIREFOX_TEST`, which swaps in `UITestAppDelegate`;
and tapping through, the second onboarding card renders blank on this simulator.)

1. Homepage: scroll down into the News stories and back to the shortcuts.
2. Tap the address bar, type `developer.mozilla.org`, tap the keyboard's go key.
3. On the MDN home page, open the hero's `CSS` link; scroll the CSS page down twice and back up,
   which collapses and restores the toolbars.
4. Back to the MDN home page; scroll it down and up.
5. Open the tab tray, open a new tab, open the main menu, open History, close it.

The pages are MDN rather than Wikipedia: in December Wikipedia's fundraising banner appears on a
random share of page loads, on articles and on the portal, and moves every link below it. The MDN
hero link sits above the page's ad slot. Homepage stories, sponsored shortcuts and MDN ads are
live content and differ between runs. Never sign in or open Sync from the menu or the tab tray.

## Known gaps

From three runs of `firefox-v1` (seed 7493) on SDK `c614f6f2`:

- Every `WKWebView` page is a grey `web` placeholder, about 45 % of the run: v1 pixel diff p50 is
  0.65 on the dark MDN home page and 0.08 on the white CSS page, text recall on web frames is
  about 0.05, and replay frames of both pages classify as `unknown`.
- During address entry the keyboard is a `keyboard` placeholder taller than the keyboard, and the
  floating edit bar above it (field and Cancel) never appears.
- The tab tray's page thumbnail is a coarse low-resolution image, without the selected-tab border.
- After New Tab, replay holds a blurred tab-zoom snapshot for about 1 s while the recording shows
  the homepage; the History sheet appears 0.5 to 1 s after the recording's.
- The homepage's disabled back and forward buttons draw as enabled.

## Compatibility

| Component | Version used |
| - | - |
| Firefox for iOS | `firefox-v162.0`, `3aa6b9aa` |
| Xcode | 27.1 (Revyl image `ios-macos-26-xcode-27.1`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
- `Sources/Instrumentation/SessionReplay/README.md`
