# Pocket Casts

**Pocket Casts**, the podcast player in the replay gap eval, is Automattic's open-source iOS app
([Automattic/pocket-casts-ios](https://github.com/Automattic/pocket-casts-ios), MPL-2.0,
[App Store](https://apps.apple.com/us/app/pocket-casts-podcast-player/id414834813)), pinned at
release tag `8.26`. It mixes UIKit (XIBs, storyboards, the collection-view Discover feed, the
podcast page and settings) and SwiftUI (onboarding in hosting controllers), with artwork-heavy rows
and a full-screen player that expands from the mini player. Logged out, it plays any public
podcast and needs no account.

```mermaid
flowchart LR
  P[pin.json] --> A[apply.sh]
  S[sdk.patch] --> A
  A --> C[Pocket Casts checkout + SDK]
  C -->|revyl build, profile from revyl.yaml| B[simulator .app]
  B -->|drive/run.py + scenario-pocketcasts.json| R[run dir]
  R -->|score_run.py + screens-pocketcasts.json| E[eval/summary.json]
```

## Files

- `pin.json`
  - : The app repository, release tag and commit, architecture, App Store link, license, and the
    SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. The app's Swift packages live in the local
    `Modules/Package.swift`, whose `XcodeTarget_podcasts` target carries the app's dependencies,
    so the patch adds the fork there, pinned by revision (products `OpenTelemetryApi`,
    `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions`, `SessionReplay`), adds
    `podcasts/Main/SessionReplayTelemetry.swift` (a synchronized folder, so no project-file change)
    and calls `SessionReplayTelemetry.start()` first in
    `AppDelegate.application(_:didFinishLaunchingWithOptions:)`. The file reads
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the environment, then from
    launch-argument `UserDefaults`, as `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`
    does, so `drive/run.py` works unchanged.
- `apply.sh <app-dir> [sdk-revision]`
  - : Clones the app at the pin, resets its tracked files, applies the patch, sets the SDK
    revision in `Modules/Package.swift` and writes the external-contributor credentials stub
    (`make external_contributor`: `ApiCredentials.tpl` with every placeholder emptied). Rerunning
    it is safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-pocketcasts.json`, `screens-pocketcasts.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/pocketcasts/apply.sh ~/pocketcasts
revyl app create --name otel-replay-pocketcasts --platform ios --json
# copy revyl.yaml to ~/pocketcasts/.revyl/config.yaml; fill in project.id (revyl init -y writes one) and app_id
revyl -C ~/pocketcasts build --build-profile replay --platform ios --json
```

No Linux-side preparation is needed. The tag pins Xcode 27.2 (`.xcode-version`), so the profile
selects `ios-macos-26-xcode-27.2`. The Release build signs nothing (`CODE_SIGNING_ALLOWED=NO`),
sets `CI=1` so the SwiftLint build phase skips, and passes no `-sdk`: `-sdk iphonesimulator`
forces the embedded watch app onto the iOS SDK, where it fails to compile. With the external
credentials stub the build copies `mock-GoogleService-Info.plist` and uses no keys. A build takes
about six minutes on Revyl's cloud runners.

## Scenario

`pocketcasts-v1`, 24 steps over about 95 s on an iPhone 18 Pro Max (440 × 956 pt): a launch wait
and 23 taps and swipes.

1. Launch. A splash cross-fades into the intro carousel, which pages through quotes on its own.
2. Get Started, then Not Now on the topics screen, Continue on the suggestions without
   following anything, and Not Now on Create your Pocket Casts account.
3. Untick Receive Notifications on the notifications sheet so no system prompt opens, then Save
   Preferences. Discover opens.
4. Scroll Discover, page the Now Boarding row sideways, and scroll back to the top in two swipes.
5. Open the first Trending podcast, scroll to its episodes and play the first one.
6. Expand the mini player to the full-screen player, open its Details tab, return to Now
   Playing, and swipe the player down to collapse it.
7. Back to Discover, then the Podcasts tab (empty), the Profile tab, Settings, a scroll of
   Settings, and back to Profile.

Discover, the podcast and its episodes are live, so artwork and titles differ between days. The
second scroll-to-top swipe matters: a tap on a list still decelerating stops it instead of opening
the row. The launch wait covers the cold-start splash, which takes about 8 s on a fresh simulator.

## Known gaps

- Web views draw as placeholders: the episode show notes fill the player's Details tab, so replay
  shows a grey crossed box over about 80 % of the screen there, and the podcast description is a
  `web` box.
- The mini-to-full-screen player expansion is not drawn: replay jumps from the episode list to
  the final player, and the player sits a few points low with the podcast page showing above it.
- The podcast header's blurred artwork backdrop is drawn opaque and full-width instead of fading
  into the page.
- Circular and rounded masks are lost (Discover network avatars draw square), label truncation is
  ignored (titles run into each other or wrap), carousel page dots are missing, and the
  navigation bar material is not drawn.
- The suggestions screen's pinned Continue button is drawn beneath the scrolling artwork grid.
- Artwork is downsampled to the SDK's 96 px image cap, so large covers are blurred.
- SwiftUI drawn text (the intro quote attribution, some toolbar buttons) shows as grey bars.
