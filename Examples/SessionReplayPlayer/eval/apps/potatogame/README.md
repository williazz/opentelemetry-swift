# Potato Game

**Potato Game**, the SpriteKit app in the replay gap eval, is an emoji-merging physics puzzle
([mick-schroeder/PotatoGame](https://github.com/mick-schroeder/PotatoGame), MIT code, CC BY-NC 4.0
assets, [App Store](https://apps.apple.com/us/app/potato-game/id6477922776)). It is SwiftUI around
two `SpriteView`s: Home draws its glass card over a full-screen `PotatoTankScene` of drifting
potatoes from the first frame, and Play opens a 9:16 `PotatoGameScene` board that fills most of the
screen under a header card. It measures renderer background capture of an SKView on a real app.
It needs no account and no network: Game Center and iCloud are optional and fall back to a local
SwiftData store.

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[Potato Game checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-potatogame.json| R[run dir]:::y
  R -->|score_run.py --screens screens-potatogame.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository, the commit (no tags upstream; `MARKETING_VERSION = 1.1`, the App Store
    version released 2025-12-09; the commit is the 2025-12-18 head of `main`), the architecture,
    the App Store URL, the licenses, and the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by
    revision (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions`, `SessionReplay`) to the `PotatoGame` target, adds
    `PotatoGame/SessionReplayTelemetry.swift` with a file reference and a Sources entry (the app
    folder is a classic group, not a synchronized one), and calls it from a new
    `PotatoGameApp.init()`. Both are inside `#if os(iOS)` because the target also builds for macOS.
    The file is Swiftfin's starter with the service name changed: it reads
    `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`,
    `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` from the environment, then from
    launch-argument `UserDefaults`, so `drive/run.py` works unchanged.
- `apply.sh <app-dir> [sdk-revision]`
  - : Clones the app at the pin, resets its tracked files, applies the patch and sets the SDK
    revision in `project.pbxproj` (and in `Package.resolved` once one exists). Rerunning it is safe.
- `revyl.yaml`
  - : The build profile for the checkout's `.revyl/config.yaml`.
- `scenario-potatogame.json`, `screens-potatogame.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors. The taps were checked on
    a Revyl iPhone 18 Pro Max (iOS 27.0) against the accessibility hierarchy and the recordings;
    the anchors were checked against the recordings' OCR. `score_run.py` drops tokens under three
    characters, so `Level 1` matches only `level`, and that also matches `Levels`. So Home, Levels,
    Collection, How to Play and Settings outrank the game screen and need anchors the game screen
    lacks, and the game screen needs only `Level 1`.

## Build

```bash
eval/apps/potatogame/apply.sh ~/.capy/work/apps/potatogame
revyl app create --name otel-replay-potatogame --platform ios --json
# copy revyl.yaml to ~/.capy/work/apps/potatogame/.revyl/config.yaml and fill in project.id and app_id
revyl -C ~/.capy/work/apps/potatogame build --build-profile replay --platform ios --json
```

No Linux-side prep and no secrets: the app has no third-party packages, no Firebase plist and no
API keys. The deployment target is iOS 17.6 and the project was last upgraded with Xcode 26.1
(`LastUpgradeCheck = 2610`, Swift 6). The profile signs to run locally (`CODE_SIGN_IDENTITY=-`)
so the iCloud and Game Center entitlements are embedded: at launch the model container calls
`CKContainer.default()`, which raises on an app with no iCloud entitlement.

## Scenario

`potatogame-v1`, 27 steps over about 75 s of waits plus action time (about 140 s per run with
session start and download) on an iPhone 18 Pro Max (440 × 956 pt): five holds and 22 taps and
swipes.

1. Launch on Home: the card over the full-screen potato tank. A swipe down only bounces the
   scroll view; no Game Center sheet shows on Revyl simulators. Hold 6 s while the potatoes drift.
2. Play next level opens level 1 with the merge tutorial over the board; Got it closes it.
3. Hold 6 s on the settled board (a still SpriteKit frame: the simulator has no device motion,
   so gravity stays at its default), then tap the peach, clover and banana clusters to merge them,
   then hold 5 s.
4. Back to Home, then Levels, Collection and How to Play, each scrolled once, and Settings.
5. Play again and hold 5 s on the board.

Every run starts from a fresh install, so level 1 and its tutorial are the same each time. The
tank's potato positions and drift are random per launch.

## Risks

- Signing. The app launches with `CODE_SIGN_IDENTITY=-` on the Revyl runner image
  `ios-macos-26-xcode-27.1`; if a later image stops embedding the iCloud entitlement, the app
  aborts at launch in `CKContainer.default()`.
- Tap targets on the board. Level 1's layout comes from bundled templates, but cluster positions
  depend on physics settling; taps that miss a cluster do nothing, which costs motion, not the run.
- Assets are CC BY-NC 4.0 and the name is a trademark: fine for this internal eval, not for
  redistributing the instrumented build.
