# KotlinConf

**KotlinConf** ([JetBrains/kotlinconf-app](https://github.com/JetBrains/kotlinconf-app), [App Store id1299196584](https://apps.apple.com/us/app/kotlinconf/id1299196584), Apache-2.0), the Compose Multiplatform architecture in the frameworks eval, is JetBrains' official conference app: one Kotlin Multiplatform client whose UI is shared Compose Multiplatform on Android, iOS, desktop and web. Its patch adds `SessionReplay` to the iOS host so `drive/run.py` can drive it unchanged; `--compose` adds Compose capture.

```mermaid
flowchart LR
  P[pin.json + sdk.patch + compose.patch]:::y -->|apply.sh| C[app checkout]:::b
  C -->|revyl build, profile replay-eval| B[Release simulator .app]:::b
  B -->|drive/run.py scenario-kotlinconf.json| R[run dir]:::y
  R -->|score_run.py --screens screens-kotlinconf.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`
  - : The app repository and commit, the architecture, the SDK revision and the Kotlin and Compose Multiplatform versions. The repository has no release tags, so the pin is main's head on 2026-12-08 (app version 40.0.5 (73)).
- `sdk.patch`
  - : `git diff` against the pinned commit: adds `app/iosApp/iosApp/ReplayTelemetry.swift`, calls `ReplayTelemetry.start()` from `AppDelegate`'s `willFinishLaunchingWithOptions`, and adds `williazz/opentelemetry-swift` to `KotlinConf.xcodeproj` pinned by revision, with products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`, `Sessions` and `SessionReplay`.
- `compose.patch`
  - : `git diff` on top of `sdk.patch`: includes the fork's `compose/opentelemetry-session-replay` as a Gradle composite build (`third_party/`), depends on it from `app/shared`'s iOS source set, wraps `App` in `SessionReplayCapture` in `main.ios.kt`, adds the `SessionReplayCompose` product and calls `ComposeSessionReplay.install()` after replay starts, and emits `eval.compose.walks` records for `eval/apps/kotlinconf/compose_cost.py`.
- `apply.sh <app-dir> [<sdk-revision>] [--compose]`
  - : Checks out the pinned commit in `<app-dir>`, applies the patches and sets the package revision, the only place the app names it. The revision defaults to `pin.json`'s. With `--compose`, it also downloads the fork's `compose/opentelemetry-session-replay` at the same revision into `third_party/`. Running it again resets the checkout; it keeps `.revyl/`.
- `revyl.yaml`
  - : The build profile for the checkout's `.revyl/config.yaml`.
- `scenario-kotlinconf.json`, `screens-kotlinconf.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.
- `privacy-kotlinconf.json`
  - : `privacy_check.py` expectations for private-arm runs only: on-screen strings that masked runs must not send. An unmasked run fails it, which shows the check sees them.
- `compose_cost.py <run-dir>`
  - : Kotlin walk time, the replay's main-thread share and the trace's dropped-frame share of one run, written to `eval/compose-cost.json`.

## Description

### Build

```bash
./apply.sh ~/kotlinconf                       # baseline
./apply.sh ~/kotlinconf <sdk-sha> --compose   # Compose capture
# .revyl/config.yaml in the checkout: project id plus revyl.yaml's build block
cd ~/kotlinconf && revyl build --build-profile replay-eval --platform ios --json
```

The iOS target's "Compile Kotlin" run-script phase calls `./gradlew :app:shared:embedAndSignAppleFrameworkForXcode`, so the profile installs Temurin 21 (the app's `jvmToolchain`) in `setup_commands` and caches it with `~/.gradle` and the Kotlin/Native toolchain in `~/.konan`. The build is Release, so the Kotlin framework is optimized, on the Xcode 26.6 image (the app's CI uses Xcode 26.2); no Android SDK is needed. A cold build takes about 7 minutes.

`ReplayTelemetry.swift` mirrors `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`'s logs, sessions and replay setup and reads the same settings from the environment or launch arguments: `OTEL_EXPORTER_OTLP_ENDPOINT`, `OTEL_SERVICE_NAME`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES`. With `--compose`, `main.ios.kt` reads `SESSION_REPLAY` and `SESSION_REPLAY_COMPOSE` the same way, from Foundation's process environment and then `UserDefaults`, so `SESSION_REPLAY_COMPOSE=off` on Revyl's `--launch-env` turns capture off in the same build.

The app shows real data logged out: its backend's public API (`kotlinconf-app-prod.labs.jb.gg/config`, `/2026/conference`) serves the 2026 schedule without a token.

### Builds

Release simulator builds of app `otel-replay-kotlinconf` (227c446c-d49f-4146-9685-9b349ee2969e) on Revyl.

| Build version | Revyl branch | SDK revision | Use |
| --- | --- | --- | --- |
| c5db0329-600a-4b45-b21e-7c39108959d7 | base | 6d1f1fa0 | baseline: kp01, kb01 to kb04 |
| c8b42aa1-854d-4f90-a13d-f0739c3bd06e | compose-capture | 1500a9af, `--compose` | probes kq01on, kq02off |
| 5757494d-2611-4ea7-92a5-abd39a6fc463 | compose-capture | 079d3a95, `--compose` | probe kq3, then the measured `kc` runs of `thesis-compose.md` |

### Scenario

`kotlinconf-v2`, 21 steps, about 100 seconds on a fresh install, no account and no network writes: the privacy notice (rejected), the notifications screen and iOS's notification alert (declined), the schedule on conference day 1, the opening keynote's session page and a scroll through its speakers, back, a schedule scroll, the speakers tab and a scroll, the Golden Kodee tab (a purple gradient page) and a scroll, the info tab, About the app and back, About the conference and back, Settings, the dark theme, and back to a dark info page. All 20 actions are touches (4 swipes, 16 taps). `kotlinconf-v1`, the first 16 steps without Golden Kodee, Settings and the dark theme, ran the baseline (kp01, kb01 to kb04) and probes kq01on, kq02off and kq3; in each, 13 or 14 of its 15 touches matched a recorded touch-down, enough for touch alignment. The Golden Kodee and dark-theme steps come from REVL-49673's KotlinConf scenario, whose baseline replayed both as a white page (pixel diff about 0.95 and 0.94).

### Known gaps

Compose Multiplatform 1.13 renders into `SurfaceMetalView`, whose layer is `CMPMetalLayer`: a plain `CALayer` subclass that presents IOSurface-backed Metal drawables through `contents`, not a `CAMetalLayer`. The UIKit walk sees a view hierarchy of `UIHostingController`, Compose's container views and that layer, none with a background, text or a Metal placeholder, so each baseline snapshot is one white shape (the window background) and every record's screen is the same `UIHostingController`. Text recall and screen agreement are 0, and pixel diff is low only because the white replay matches KotlinConf's mostly white screens. Touches and taps are recorded, so alignment works.

With `--compose`, `SessionReplayCapture` walks Compose's layout tree and the `SessionReplayCompose` bridge draws it in place of the `CMPMetalLayer` view; see `compose/opentelemetry-session-replay/README.md` for what it draws and its limits.

### Results

Baseline (build c5db0329, `kotlinconf-v1`, kp01 and kb01 to kb04): text recall 0 and screen agreement 0 in every run, so KotlinConf classifies as blind; per-run mean pixel diff 0.150 to 0.166.

Compose capture (build 5757494d, `kotlinconf-v2`, `kc01` to `kc25`, `thesis-compose.md` on dev/session-replay-compose): passes. Median per-run pixel diff falls from 0.249 to 0.130 (−0.120, 95 % CI [−0.121, −0.116]); Golden Kodee from 0.897 to 0.149 and the dark theme from 0.795 to 0.094. Text recall and screen agreement are 0.968 each, so the after arm classifies as works. Lag p50 is 81 ms. Kotlin walks average 0.53 ms, at most 0.1 % of wall time. Dropped frames rise by 0.03 pp (CI [−0.10, +0.13] pp). All five private runs pass `privacy_check.py` with `privacy-kotlinconf.json`.

Remaining gaps with capture: Coil `AsyncImage` content (Info's logo, speaker photos, Golden Kodee avatars) is missing, because its painter lives in a Coil-internal modifier node. Material switches draw their track without the thumb. The theme previews in Settings lose their rounded corners.
