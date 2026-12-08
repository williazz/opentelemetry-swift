# Mlem for Lemmy

**`eval/apps/mlem`**, part of the replay-fidelity eval, pins Mlem, a published App Store Lemmy
client ([App Store](https://apps.apple.com/us/app/mlem-for-lemmy/id6450543782),
[mlemgroup/mlem](https://github.com/mlemgroup/mlem), GPL-3.0), and adds the `SessionReplay` SDK to
it. Mlem is a native SwiftUI app (App life cycle, `NavigationStack`, an iOS 26 tab bar, Nuke and
SDWebImage image loading, LemmyMarkdownUI comments). Logged out, it browses lemmy.world as a guest.
It pairs with [`voyager`](../voyager/README.md): the same Lemmy content and the same post, drawn
natively instead of in a web view.

```mermaid
flowchart LR
  P[pin.json] --> A[apply.sh]
  S[sdk.patch] --> A
  A --> C[Mlem checkout + SDK]
  C -->|revyl build, profile from revyl.yaml| B[simulator .app]
  B -->|drive/run.py + scenario-mlem.json| R[run dir]
  R -->|score_run.py + screens-mlem.json| E[eval/summary.json]
```

## Files

- `pin.json`
  - : The app repository, release tag `release-2.6.1` (the App Store version) and commit, the
    `MlemApiTypes` submodule commit, the architecture, the license with a permalink to it, and the
    SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by revision
    (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions`, `SessionReplay`) to the `Mlem` target, adds
    `Mlem/App/Models/Events/SessionReplayTelemetry.swift` (a folder the target syncs, so the
    project needs no file reference), and calls it first in `MlemApp.init()`. It reads
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the environment, then from
    launch-argument `UserDefaults`, as `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`
    does, so `drive/run.py` works unchanged. `SESSION_REPLAY_TRACE` is read by the SDK itself.
- `apply.sh <app-dir> [sdk-revision]`
  - : Clones the app at the pin with its submodule, resets tracked files, applies the patch and
    sets the SDK revision in `project.pbxproj`. `.revyl/` and `build/` are kept. Rerunning it is
    safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-mlem.json`, `screens-mlem.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/mlem/apply.sh ~/mlem
revyl app create --name otel-replay-mlem --platform ios --json
(cd ~/mlem && revyl init -y)   # writes .revyl/config.yaml with a project.id
# replace its build section with revyl.yaml's and fill in app_id
revyl -C ~/mlem build --build-profile replay --platform ios --json
```

`revyl build` doesn't upload git submodules, so setup clones `MlemApiTypes` at the pinned commit.
The target's `Swiftlint` phase runs `swiftlint lint --strict` whenever SwiftLint is on `PATH`; the
image's SwiftLint is newer than the app's and fails the build on its new default rule
`legacy_swiftui_aspect_ratio` across 40 of the app's own files, so setup turns that phase into an
echo on the runner. `xcodebuild` builds the `Mlem` scheme in Release for the generic iOS Simulator,
passing only `-destination` (swift-dependencies' macro plugin must still build for the host), and
signs ad hoc (`CODE_SIGN_IDENTITY=-`) so `KeychainAccess` works. Cloud builds took about two
minutes with a warm cache.

The profile pins `ios-macos-26-xcode-26.6`, the closest image to upstream CI's Xcode 26.4. The app
uses the scene life cycle (`WindowGroup`, `UIApplicationSceneManifest_Generation`), so Xcode 27
images should also work; they weren't tried.

## Scenario

`mlem-v1`, 20 steps over about 80 s on an iPhone 18 Pro Max (440 × 956 pt): a 12 s launch wait, 11
taps, 5 swipes and 2 typed searches. The app opens straight into the guest Local feed of
lemmy.world; there is no onboarding.

1. Scroll the Local feed twice.
2. Open the Search tab and type `pics`; the Communities scope lists matching communities.
3. Clear the query, type `Jehan Pages` and pick the Posts scope.
4. Open the top result, an old post with an image and 211 comments (lemmy.world/post/41527898,
   the post Voyager's scenario opens), tap its image to open the viewer, close it, and scroll the
   comments twice.
5. Back to the results, then close the search.
6. Open the Settings tab, open Media & Links and go back, then scroll Settings.
7. Return to the Feeds tab.

The Local feed is live, so its posts differ between runs; the search makes the communities, the
post, its image and its comments the same in every run. Nothing logs in, votes or posts; the swipes
are vertical, so they never trigger Mlem's swipe actions.

## Known gaps

From three runs on build `354d99c1` (seed 49688, n = 3, medians):

- **The first snapshot is invalid JSON, so replay is blank for the first 44 s.** A SwiftUI
  backing view (id 96) has `CGRect.infinite` bounds and is encoded as `"f":[-inf,-inf,inf,inf]`:
  the value passes `JSONWriter.number`'s `isFinite` guard, ×10 overflows to ±inf, and `%.0f`
  prints `inf`. Both players drop that keyframe and every mutation after it until the image
  viewer's presentation sends the next full snapshot, about 44 s into the video. About half the
  4 fps samples (179–185 of 354–365) have no replay, and only the 9 touches after it match. This
  is the defect NetNewsWire hit, through a different view.
- **Returning to the feed is dropped the same way.** The mutation that brings view 96 back when the
  Feeds tab reopens carries the same `inf` frame, so replay stays on Settings for the last 13–16 s
  (52–64 samples), which is most of the screen-agreement loss (0.51–0.56).
- Pixel diff and SSIM are scored only where replay exists, from the image viewer on, so they leave
  out the blank first half.
- SF Symbols are lost: settings row icons, the post action bar, the image viewer's close and
  toolbar buttons draw as empty or grey squares.
- The navigation bar's material isn't drawn, so scrolled post content shows through the title.
- The keyboard is out of process and draws as a `keyboard` placeholder (inside the blank half).

## Compatibility

| Component | Version used |
| - | - |
| Mlem | `2.6.1`, `db6fac0c` (`release-2.6.1`); MlemApiTypes `a83b49d0` |
| Xcode | 26.6 (Revyl image `ios-macos-26-xcode-26.6`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../voyager/README.md`](../voyager/README.md), the same Lemmy content in a web view
- [`../../../drive/run.py`](../../../drive/run.py)
- `Sources/Instrumentation/SessionReplay/README.md`
