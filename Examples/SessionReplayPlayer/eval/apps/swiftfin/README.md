# Swiftfin

**Swiftfin**, the media-client app in the replay gap eval, is Jellyfin's native iOS client
([jellyfin/Swiftfin](https://github.com/jellyfin/Swiftfin), MPL-2.0,
[App Store](https://apps.apple.com/us/app/swiftfin/id1604098728)). It is SwiftUI throughout, with
image-heavy poster rows (`CollectionHStack`) and grids (`CollectionVGrid`) loaded by Nuke, a
poster wall behind the user picker, sheets, and a full-screen video player. The eval signs in to
Jellyfin's public stable demo server (`https://demo.jellyfin.org/stable`, user `demo`, empty
password), which is reset daily and changes nothing beyond the playback position it records.

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[Swiftfin checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-swiftfin.json| R[run dir]:::y
  R -->|score_run.py --screens screens-swiftfin.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, release tag (`1.7.1`, the App Store version) and commit, the
    architecture, the App Store URL, the license, and the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by
    revision (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions`, `SessionReplay`) to the `Swiftfin iOS` target, adds
    `Swiftfin/App/SessionReplayTelemetry.swift` (the folder is a synchronized group, so no
    file reference is needed), and calls it first in `SwiftfinApp.init()`. The file reads
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the environment, then from
    launch-argument `UserDefaults`, like Ice Cubes' and Wikipedia's patches, so `drive/run.py`
    works unchanged.
- `apply.sh <app-dir> [sdk-revision]`
  - : Clones the app at the pin, resets its tracked files, applies the patch and sets the SDK
    revision in `project.pbxproj` (and in `Package.resolved` if a pin for the fork exists).
    Rerunning it is safe.
- `revyl.yaml`
  - : The build profile for the checkout's `.revyl/config.yaml`.
- `scenario-swiftfin.json`, `screens-swiftfin.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/swiftfin/apply.sh ~/.capy/work/apps/swiftfin
revyl app create --name otel-replay-swiftfin --platform ios --json
# copy revyl.yaml to ~/.capy/work/apps/swiftfin/.revyl/config.yaml and fill in project.id and app_id
revyl -C ~/.capy/work/apps/swiftfin build --build-profile replay --platform ios --json
```

No Linux-side prep is needed. The profile uses the `ios-macos-26-xcode-27.1` image (upstream CI
builds 1.7.1 with Xcode 27.1) and installs SwiftFormat and SwiftLint from the app's `Brewfile`,
because the iOS target runs both as build phases. Two flags differ from the other apps:

- No `-sdk iphonesimulator`, only `-destination 'generic/platform=iOS Simulator'`. `-sdk` also
  builds the app's local macro plugins (`SwiftfinMacros`, `StatefulMacro`) for the simulator, and
  the compiler then fails with "produced malformed response" for every macro use.
- Signed to run locally (`CODE_SIGN_IDENTITY=-`) rather than `CODE_SIGNING_ALLOWED=NO`. Swiftfin
  keeps the access token in the keychain; an unsigned simulator app has no entitlements, the
  keychain write fails, and every request after sign-in returns 401.

The Release build takes about three to five minutes on Revyl's cloud runners.

## Scenario

`swiftfin-v2`, 22 steps over about 88 s (run window, flush included) on an iPhone 18 Pro Max
(440 × 956 pt, iOS 27.0): a launch wait, 13 taps, 5 swipes and 3 typed fields.

1. Launch on the connect prompt, open the Connect sheet, type the demo server URL and connect. The
   user picker shows over the server's poster wall once it loads.
2. Add user, type `demo` (empty password) and sign in. Home shows the Continue, Recently Added and
   Latest Movies rows.
3. Swipe the Continue and Recently Added rows left (horizontal poster scrolls).
4. Open the Search tab, type `dracula` and open the one result, Dracula (1931). Scroll its detail
   page down and back to the top.
5. Play it for about 11 s, tap to show the player controls, then tap the close button twice. A tap
   toggles the controls, so if they were already up the first tap hides them and the second
   closes the player (the run ends this step on the detail page); otherwise the first closes the
   player and the second goes back to the search results.
6. Tap the search bar's cancel button. Back on the results the search field takes focus again and
   the keyboard lifts the tab bar above it; cancel drops the keyboard and shows the search
   suggestions, so the tab bar is back at the bottom on either path (on the detail page the tap
   lands on empty header).
7. Open the Media tab, the Movies library grid, and scroll the grid.

The movie is reached through search because the home rows follow the shared demo server's
contents, which change, so a fixed tap on a home poster doesn't always open the same movie. The
demo server is shared and slows down when three runs hit it at once, so the waits after sign in,
opening the movie, starting playback and opening Media are long; shorter ones made runs miss
playback or the Movies grid. Continue and the favourite and watched badges follow other visitors,
and playback resumes where the last visitor stopped.

## Known gaps

Ranked by screen time times pixel difference over runs `swl02`, `swl03` and `swm02` (v1 viewer):

1. Item detail header. The backdrop is drawn sharp and full size instead of blurred under a
   gradient, the header content sits about 24 pt lower, and the overview text runs past its
   three-line truncation into "SEE MORE" and the rating badges. Detail pages are about 25 s of
   each run at a median pixel difference of 0.44, the largest single cost.
2. Video. The player's video surface is a grey placeholder for the whole playback, and the
   player draws grey edge to edge while it loads. The transport buttons lose their SF Symbols.
3. System keyboard. It is a grey "keyboard" placeholder on the connect, sign-in and search
   screens, about 10 s per run.
4. Symbols and badges. Favourite hearts, watched checks and progress bars on posters become thin
   white bars; rating icons and the add-user plus are missing.
5. Bar material. The Movies navigation bar and filter pills draw see-through, so grid rows
   scrolled under them show, and the filter pill icons are grey bars.
6. Transitions. The zoom transition into a search result and sheet animations are not
   replayed; the Connect sheet's labels turn into grey bars for about 1.5 s while the URL is
   typed.

Remote images (posters, backdrops, cast photos) are drawn, unlike Ice Cubes' avatars.
