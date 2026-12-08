# NetNewsWire

**NetNewsWire**, a UIKit app in the replay-fidelity eval, is the open-source RSS reader
([Ranchero-Software/NetNewsWire](https://github.com/Ranchero-Software/NetNewsWire), MIT) published
on the App Store as
[NetNewsWire: RSS Reader](https://apps.apple.com/us/app/netnewswire-rss-reader/id1480640210). It is
text-heavy: a collection-view feeds sidebar, a table-view timeline, a `WKWebView` article view and
SwiftUI settings, under iOS 26 Liquid Glass bars. It needs no account: a fresh install subscribes
the local "On My iPhone" account to the default feeds and fetches them over the network.

```mermaid
flowchart LR
  P[pin.json] --> A[apply.sh]
  S[sdk.patch] --> A
  A --> C[NetNewsWire checkout + SDK]
  C -->|revyl build, profile from revyl.yaml| B[simulator .app]
  B -->|drive/run.py + scenario-netnewswire.json| R[run dir]
  R -->|score_run.py + screens-netnewswire.json| E[eval/summary.json]
```

## Files

- `pin.json`
  - : The app repository, the App Store release tag `iOS-7.3.1-7244` and its commit, the App Store
    URL, the license, the architecture, and the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by revision
    (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions`, `SessionReplay`) to the `NetNewsWire-iOS` target, the resolved pins in
    `Package.resolved`, and a `ReplayTelemetry` enum in `iOS/AppDelegate.swift` that starts replay
    first in `application(_:didFinishLaunchingWithOptions:)`, configured like
    `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`: `OTEL_EXPORTER_OTLP_ENDPOINT`,
    `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and
    `SESSION_REPLAY_TOUCHES` come from the environment, then launch-argument `UserDefaults`.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Clones the app at the pin (or reuses `<app-dir>`), resets the files the patch touches,
    applies it and sets the SDK revision in `project.pbxproj` and `Package.resolved`. Rerunning it
    is safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-netnewswire.json`, `screens-netnewswire.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/netnewswire/apply.sh ~/netnewswire
revyl app create --name otel-replay-netnewswire --platform ios --json
# write ~/netnewswire/.revyl/config.yaml: a `project: {id: <uuid>}` line, then revyl.yaml with app_id filled in
revyl -C ~/netnewswire build --build-profile replay --platform ios --json
```

The profile uses Revyl's `ios-macos-26-xcode-26.6` image, the Xcode the app's own CI uses, and
builds Release for the simulator unsigned. It follows the app's CI (`.github/workflows/ci.yml`)
in two ways:

- The setup command runs `buildscripts/updateSecrets.sh`, which generates the gitignored
  `Modules/Secrets/Sources/Secrets/SecretKey.swift` (empty keys; no sync service is used). The
  scheme's pre-action runs it too, but too late for the package's file list.
- `-DSKIP_APP_GROUP_ACCESS` is the app's flag for unsigned builds: without signing there is no app
  group container, and `ExtensionContainersFile` force-unwraps it at launch.

Derived data goes to `$HOME`, outside the checkout, because that pre-action expands every `*.gyb`
under the checkout, and swift-atomics' test templates in a package checkout fail. No Linux-side
preparation is needed. The build took 3 min 15 s on a cloud runner.

## Scenario

`netnewswire-v1`, 21 steps over about 84 s on an iPhone 18 Pro Max (440 × 956 pt): a launch wait,
12 taps and 8 swipes. No text is typed and nothing leaves the device but feed fetches.

1. Launch on Feeds while the default feeds refresh; decline the notification prompt.
2. Scroll the feeds sidebar and back, which collapses and restores the large title.
3. Open Daring Fireball, scroll its timeline twice and back once.
4. Open the article under the middle of the screen (a push into the web view), scroll it twice,
   then the next-article button swaps the article in place.
5. Back to the timeline and to Feeds.
6. Open the Settings sheet, push General and back, scroll the sheet, close it with Done.
7. Open All Unread (every feed's timeline, with feed icons) and scroll it.

Feeds are live, so the timeline and the article differ between runs; the scenario taps by position,
which lands on some article whatever the content.

## Known gaps

Measured on three runs at SDK `c614f6f2` (`net01` to `net03`).

- **No replay at all as shipped.** Every `session.replay.snapshot` body holds
  `"f":[-inf,-inf,inf,inf]`: the main window has a layer with near-infinite bounds, and
  `JSONWriter.number` checks `isFinite` before it scales by 10, so the scaled value overflows to
  infinity and `%.0f` writes `inf`. The body is not JSON, so both players drop every snapshot and
  then every mutation, and `score_run.py` reports `no_replay`. The other numbers come from copies
  whose replay bodies had `inf` replaced by ±100000.
- **The main window is blank even then.** On the feeds list, timeline, article and All Unread,
  that layer is the only wireframe in the window (a grey background), so replay shows an empty
  screen for about 80 % of the run; text recall p50 is 0. Only the Settings sheet, which is
  presented from another view hierarchy, is drawn. The cause has not been confirmed on a device.
- Pixel diff stays near 0.075 despite this: the app is mostly white and replay draws white, so the
  missing dark text counts for little of the frame. Text recall and screen agreement (about
  0.13) show the loss.
- In Settings, the Done button's checkmark glyph is missing, and the push to General shows the
  previous screen until the next walk.
- The article body is a `WKWebView`, which replay would draw as a placeholder.

## Compatibility

| Component | Version used |
| - | - |
| NetNewsWire | `iOS-7.3.1-7244`, `e4a01acf` (App Store 7.3.1) |
| Xcode | 26.6 (Revyl image `ios-macos-26-xcode-26.6`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
