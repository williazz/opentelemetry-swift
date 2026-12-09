# Voyager for Lemmy

**`eval/apps/voyager`**, part of the replay-fidelity eval, pins Voyager, a published App Store
Lemmy client ([App Store](https://apps.apple.com/us/app/voyager-for-lemmy/id6451429762),
[aeharding/voyager](https://github.com/aeharding/voyager), AGPL-3.0), and adds the
`SessionReplay` SDK to it. Voyager is a hybrid app: its whole UI is Ionic React running in one
Capacitor `WKWebView`, and the native side is an app delegate, the bridge view controller and
plugins. It tests replay of a web-rendered, image-heavy app. Logged out, it browses a public Lemmy
instance (lemmy.zip) as a guest.

```mermaid
flowchart LR
  P[pin.json] --> A[apply.sh]
  S[sdk.patch] --> A
  A --> C[Voyager checkout + SDK]
  C -->|revyl build: pnpm install, build, cap sync ios, xcodebuild| B[simulator .app]
  B -->|drive/run.py + scenario-voyager.json| R[run dir]
  R -->|score_run.py + screens-voyager.json| E[eval/summary.json]
```

## Files

- `pin.json`
  - : The app repository, release tag `2.49.1` (the App Store version) and commit, the
    architecture, the license with a permalink to it, and the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by revision
    (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions`, `SessionReplay`) to the `App` target beside Capacitor's local `CapApp-SPM`
    package, its `Package.resolved` pins (as Xcode resolved them on the build image), and a
    `ReplayTelemetry` enum in `ios/App/App/AppDelegate.swift`, called first in
    `application(_:didFinishLaunchingWithOptions:)`. It reads `OTEL_EXPORTER_OTLP_ENDPOINT`,
    `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and
    `SESSION_REPLAY_TOUCHES` and `SESSION_REPLAY_WEB_VIEWS` (`on` turns on `capturesWebViews`; the scenario sets it) from the environment, then from launch-argument `UserDefaults`, as
    `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift` does, so `drive/run.py` works
    unchanged. `SESSION_REPLAY_TRACE` is read by the SDK itself.
- `apply.sh <app-dir> [sdk-revision]`
  - : Clones the app at the pin, resets its tracked files, applies the patch and sets the SDK
    revision in `project.pbxproj` and `Package.resolved`. Ignored files (`node_modules`, `dist`,
    the synced `ios/App/App/public`) and `.revyl/` are kept. Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-voyager.json`, `screens-voyager.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/voyager/apply.sh ~/voyager
revyl app create --name otel-replay-voyager --platform ios --json
# copy revyl.yaml to ~/voyager/.revyl/config.yaml; fill in project.id (any UUID) and app_id
revyl -C ~/voyager build --build-profile replay --platform ios --json
```

`revyl build` uploads only tracked and unignored files, so the web bundle and the Capacitor
plugins' Swift packages (under `node_modules`) are made on the runner by the profile's
`setup_commands`, as the app's own release workflow does: `pnpm install --frozen-lockfile`,
`CI_PLATFORM=ios pnpm build` (Vite, single chunk) and `pnpm exec cap sync ios`. The same three
commands work on Linux (Node 24, pnpm 11.20 from `packageManager`) and leave the tracked tree
unchanged, so `CapApp-SPM/Package.swift`'s pnpm paths match the lockfile. Then `xcodebuild` builds
the `App` scheme in Release for the generic iOS Simulator with `CODE_SIGNING_ALLOWED=NO`; the
embedded watch app builds for watchsimulator. Cloud builds took under two minutes.

The profile pins `ios-macos-26-xcode-26.6`. Built with Xcode 27.1 the app compiles but does not
launch on iOS 27: 2.49.1's app delegate has no scene life cycle, and UIKit refuses with
"UIScene life cycle is required for apps built with this SDK". The app's `main` has since adopted
a scene delegate.

## Scenario

`voyager-v1`, 18 steps over about 74 s on an iPhone 18 Pro Max (440 × 956 pt): a launch wait, 13
taps, 6 swipes and one typed search. The app opens straight into the guest All feed; there is no
onboarding.

1. Scroll the All feed twice.
2. Open the Search tab, type `Jehan Pages`, and tap Posts with "Jehan Pages".
3. Open the top result (sort Top), an old post with an image and 210 comments
   (lemmy.world/post/41527898), tap its image to open the lightbox, close it, and scroll the
   comments twice.
4. Back to the results and back to the search options.
5. Open the Settings tab, open Appearance, scroll it and go back.
6. Return to the Posts tab.

The All feed is live, so its posts differ between runs; the search makes the post, its image and
its comments the same in every run. Nothing logs in, votes or posts; the swipes are vertical, so
they never trigger Voyager's swipe-to-vote.

## Known gaps

From three runs on build `628206a7` (seed 49673, n = 3, medians):

- The whole UI is one `WKWebView`, which replay draws as a single full-screen `web` placeholder
  (`CAPBridgeViewController`) for the whole run, so text recall is 0 and screen agreement is 0 on
  every screen. Pixel diff understates it on light text-only screens (settings, comments: about
  0.03), because the placeholder's grey is within pixelmatch's threshold of the app's white and
  grouped-grey backgrounds. Image-heavy screens (feed, results, post) read 0.26 to 0.58.
- Nothing inside the web view moves: replay changes 0 to 0.35 times a second in motion windows
  against 24 to 26 in the video, and 18 of 21 video changes have no replay change. Scrolls, Ionic's
  page pushes and the image lightbox are invisible.
- The image lightbox is a black full-screen viewer, so those 3 s read pixel diff 0.98.
- The keyboard is out of process and appears as a `keyboard` placeholder.
- The All feed is live content, so feed frames differ between runs; still-window pixel diff ranges
  0.04 to 0.17 across runs mostly from that.

## Compatibility

| Component | Version used |
| - | - |
| Voyager | `2.49.1`, `05d74220` |
| Capacitor | 8.5.1, Ionic React 9.0.3 (`voyager-ionic-core`) |
| Xcode | 26.6 (Revyl image `ios-macos-26-xcode-26.6`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
- `Sources/Instrumentation/SessionReplay/README.md`
