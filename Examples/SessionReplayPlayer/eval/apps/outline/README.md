# Outline Client (Cordova)

**`eval/apps/outline`**, part of the replay-fidelity eval, pins the Outline Client, a published App
Store VPN client ([App Store](https://apps.apple.com/us/app/outline-app/id1356177741),
[OutlineFoundation/outline-apps](https://github.com/OutlineFoundation/outline-apps), Apache-2.0),
and adds the `SessionReplay` SDK to it. Outline's iOS app is an Apache Cordova app: its whole UI is
Lit and Polymer web components (Material web) in cordova-ios's `WKWebView` (`CDVWebViewEngine`),
with an Objective-C app delegate category, a Swift package (`OutlineAppleLib`) and a Go tun2socks
framework for the VPN extension. Logged out, without a server, the app still shows its whole UI:
the privacy notice, the add-key dialog, the empty server list, the drawer, About, the language
list, the feedback form and the licenses.

It is the frameworks eval's Cordova app (thesis-frameworks.md on `dev/session-replay-frameworks`,
44b9dce3), measured in two arms: web view capture off (SDK `6d1f1fa0`) and on (SDK
`dev/session-replay-webview` `1767ed55`, `SessionReplayConfig(capturesWebViews: true)`).

```mermaid
flowchart LR
  P[pin.json] --> A[apply.sh]
  S[sdk.patch] --> A
  A --> C[Outline checkout + SDK]
  C -->|revyl build: Node 24, Go 1.25, npm ci, cordova/setup ios, xcodebuild| B[simulator .app]
  B -->|drive/run.py + scenario-outline.json| R[run dir]
  R -->|score_run.py + motion_score.py v1| E[eval/summary.json, motion-v1.json]
  R -->|live_frames.mjs + motion_score.py frames + live_text.py| W[motion-frames.json, live-text.json]
```

## Why this app

Outline is a published, maintained open-source Cordova app whose UI works without an account (tag `client_ios/v1.23.0-rc.1` is the App Store's 1.23.0). Moodle's app is Cordova too but shows
nothing before a login; lichobile moved to Capacitor.

## Files

- `pin.json`
  - : The app repository, tag and commit, architecture, license, and the two SDK revisions.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by revision
    to `OutlineAppleLib/Package.swift` with a new `OutlineReplay` target in the `OutlineAppleLib`
    product (which the Outline target already links), and `ReplayTelemetry` in that target: it reads
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the environment, then from
    launch-argument `UserDefaults`, as `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`
    does. `AppDelegate+Outline.m` calls `[ReplayTelemetry start]` first in
    `application:didFinishLaunchingWithOptions:`, before Cordova's own launch creates the web view.
    Both files are Outline sources that its `cordova/setup` action links or rsyncs over the
    generated `platforms/ios`, so nothing is patched after `cordova prepare`.
- `apply.sh <app-dir> [sdk-revision] [web-views]`
  - : Clones the app at the pin, applies the patch and sets the SDK revision. With `web-views` it
    also passes `capturesWebViews: setting("SESSION_REPLAY_WEB_VIEWS") == "on"`, for an SDK that has
    the parameter. `web-views-budget` also reads `webViewBytesPerMinute` from
    `SESSION_REPLAY_WEB_VIEW_BYTES_PER_MIN` (a diagnostic build; the measured `on` arm uses
    `web-views` and the SDK's 1 MB default).
- `revyl.yaml`
  - : The `replay` build profile.
- `scenario-outline.json`, `screens-outline.json`
  - : The `drive/run.py` tour and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/outline/apply.sh ~/outline-off                                              # capture off
eval/apps/outline/apply.sh ~/outline-web 1767ed55114bad87274571309b1084f5ba7201ff web-views
revyl app create --name otel-replay-outline --platform ios --json
# copy revyl.yaml to each checkout's .revyl/config.yaml; fill in project.id and app_id
revyl -C ~/outline-off build --build-profile replay --platform ios --json
```

The image has Node 22 and no Go; the repository's `engines` field requires Node 24 and `go.mod`
Go 1.25, so the profile installs both first (Go 1.27 refuses the `gotypesalias=0` GODEBUG that the
gomobile step sets). Then `npm ci` and `npm run action client/src/cordova/setup ios` (webpack,
`gomobile bind` of Tun2socks.xcframework, `cordova prepare ios`, rsync of `src/cordova/apple/xcode`),
and `xcodebuild` of the `Outline` scheme of `client.xcworkspace` for the generic iOS Simulator with
`CODE_SIGNING_ALLOWED=NO`, on `ios-macos-26-xcode-26.6`. Cloud builds take about 6 minutes.

| Arm | SDK | Build version id |
| --- | --- | --- |
| `off` | `6d1f1fa0` | `21f04a7a-b59d-47b8-abc8-9f69325dfb4c` (job `a352853c`) |
| `on` | `1767ed55`, launched with `SESSION_REPLAY_WEB_VIEWS=on` | `341c9b98-f367-4c5d-94fd-c0294d467948` (job `4872eead`) |

## Scenario

`outline-v1`, 22 steps over about 85 s on an iPhone 18 Pro Max (440 × 956 pt): a 12 s launch wait
on the privacy notice, Got it, cancel the add-key dialog, then from the drawer About, Change
Language (two scrolls of the language list), Feedback (types "Replay eval note" into the
description and closes the keyboard), Licenses (one scroll), and the + button's add-key dialog,
cancelled. Each page is left by its back arrow. Nothing is live content.

## Amendment to thesis-frameworks.md (written before the measured runs)

The thesis classifies by `score_run.py`'s text recall and screen agreement. Those read the
replay's text from wireframe strings, so a page the live `<otel-session-replay>` element plays
from `session.replay.web` (rrweb) records scores no text there, whatever it shows. For the
Cordova arms, before any measured run:

1. Both arms are also scored on frames of the live element (`dev/session-replay-viewer-webview`
   96f9f8e3's `embed/`), rendered in headless Chromium by `eval/live_frames.mjs` and scored by
   `eval/motion_score.py --viewer frames` from `dev/session-replay-webview` 1767ed55 (which has
   both; 96f9f8e3 itself has neither file).
2. `eval/live_text.py` (this branch) OCRs those live frames with `score_run.py`'s tesseract
   settings at `score_run.py`'s samples and gives text recall (live-frame OCR tokens against the
   video's) and screen agreement (both frames classified with `screens-outline.json`).
3. Each arm is classified by the thesis rule on the live-frame text recall (still samples) and
   live-frame screen agreement. `score_run.py`'s wireframe values and the V1 pixel diff are
   reported beside them, as are `text_recall_web_still` and `pixel_diff_web_*`.

Live-frame OCR is OCR against OCR, so it is a stricter test than wireframe strings (both sides'
OCR errors count). For the `off` arm both measures should agree near 0.

## Known gaps

Measured runs (seed 49754), classified on live-frame text recall (still) and live-frame screen
agreement per the amendment:

| Arm | Runs | Live text recall | Live screen agreement | Wireframe text recall / agreement | Class |
| - | - | - | - | - | - |
| `off` (6d1f1fa0) | com03, com05, com07 | 0.0 | 0.0 | 0.0 / 0.0 | blind |
| `on` (1767ed55, 1 MB/min) | com01, com02, com04 | 0.36 | 0.31 | 0.0 / 0.0 | partial |
| diagnostic (1767ed55, 20 MB/min) | cob01, cob02 (seed 49755) | 1.0 | 0.99 | 0.0 / 0.0 | not classified |
| `on` (f224fc1a, 2 MB/min default) | cor01, cor02, cor03 (seed 49756) | 0.91 | 0.85 | 0.0 / 0.0 | works |

- Web view without web capture
  - : The whole UI is one `WKWebView`, which the `off` arm replays as one grey placeholder.
- Web capture starved by its budget
  - : Outline keeps every page in the DOM (1384 shadow roots, the licenses text among them), so
    rrweb's first full snapshot is about 1.1 MB in 8 chunks. That spends the default
    `webViewBytesPerMinute` (1 MB) at launch, and the SDK drops every incremental event for the
    rest of the minute (com01: 434 events, 318,555 bytes), among them the adopted shadow-root
    stylesheets. The live player shows the launch privacy sheet, unstyled, until the next full
    snapshot at 60 s, then that page frozen. With 20 MB/min nothing is dropped (cob01: 44
    records, 2.84 MB) and the replay tracks the recording on every screen.
- Images
  - : `<img>` sources are app-bundle URLs the player can't load, so the logo and the privacy
    lock show their alt text.
- Native chrome
  - : The status bar and keyboard are outside the web view; the live element draws neither.

### Rerun on f224fc1a

`dev/session-replay-webview` f224fc1a lets a full snapshot overdraw the byte bucket, drops only
until the refill repays the overdraft (then re-snapshots), and defaults the cap to 2 MB/min. The
`on` arm rebuilt on it with the default cap (build `36be211b-a090-4c41-826e-b9b32a635f92`), run
and scored as before, **works**:

| Run | Session | Live text recall (still) | Live screen agreement | Live pixel diff motion / still | Web text recall (still) | `otel.replay.dropped` | Web records (raw bytes) | Logs wire KB/min | Main-thread share |
| - | - | - | - | - | - | - | - | - | - |
| cor01 | 9eb67622 | 0.909 | 0.837 | 0.059 / 0.058 | 1.0 | none | 46 (2.84 MB) | 291 | 0.0011 |
| cor02 | 51f4be8b | 0.909 | 0.846 | 0.057 / 0.058 | 1.0 | none | 44 (2.84 MB) | 292 | 0.0017 |
| cor03 | 811b2be1 | 1.0 | 0.991 | 0.055 / 0.058 | 1.0 | none | 44 (2.84 MB) | 298 | 0.0017 |

Each run sends two full snapshots, at launch and at the periodic checkout about 61 s in, and
drops nothing. Every screen scores 0.79 or more on text recall. Home is the exception on screen
agreement (0.51 in cor01 and cor02): after the last Cancel, the replay keeps the Add VPN access
key dialog for the last 11 s, since no web record arrives after the tap's batch (cor03 closed it).
Images still show their alt text.

The trace run `com06` (`off` build) showed no walk holes (164 walks; the longest SDK gap,
880 ms, is at launch). `score_run.py`'s lag is null on every run: the wireframe never changes
screen.

## Compatibility

| Component | Version used |
| - | - |
| Outline | `client_ios/v1.23.0-rc.1`, `40b2a230` (App Store 1.23.0) |
| cordova-ios | `apache/cordova-ios#1a5cd45e` (from `client/package.json`) |
| Xcode | 26.6 (Revyl image `ios-macos-26-xcode-26.6`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |
