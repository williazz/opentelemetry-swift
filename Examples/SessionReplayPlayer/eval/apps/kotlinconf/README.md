# KotlinConf

**`eval/apps/kotlinconf`**, part of the replay-fidelity eval, pins JetBrains' KotlinConf app and
adds the `SessionReplay` SDK to it, so `drive/run.py` and `score_run.py` can score replay on a
published Compose Multiplatform app: the whole UI is one Compose scene that Skia (Skiko) draws into
a single Metal view inside a SwiftUI `App`, the way Flutter draws into its own layer. It is the
eval's Compose Multiplatform architecture.

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[KotlinConf checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml: JDK 21, xcodebuild runs gradlew| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-kotlinconf.json| R[run dir]:::y
  R -->|score_run.py --screens screens-kotlinconf.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

The app is [KotlinConf](https://apps.apple.com/us/app/kotlinconf/id1299196584) on the App Store
(40.0.4), built from [JetBrains/kotlinconf-app](https://github.com/JetBrains/kotlinconf-app) at
`3fa62abd`, the commit "Prepare release 40.0.4 (72)"; the repository has no release tags. It is
licensed under the Apache License 2.0
([`LICENSE`](https://github.com/JetBrains/kotlinconf-app/blob/3fa62abdd72fcb9d280f617881b2c7012f8b61d4/LICENSE)),
SPDX `Apache-2.0`.

## Files

- `pin.json`
  - : The app repository, release and commit, the architecture, App Store URL, license, and the
    SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by revision
    (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions`, `SessionReplay`) to the `iosApp` target, adds `app/iosApp/iosApp/ReplayTelemetry.swift`
    and calls `ReplayTelemetry.start()` first in the `AppDelegate`'s
    `application(_:didFinishLaunchingWithOptions:)`, which the SwiftUI `App` adopts through
    `@UIApplicationDelegateAdaptor`. The Swift file is the `ReplayTelemetry` of
    `../wikipedia/sdk.patch`: `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`,
    `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` come from
    the environment, then launch-argument `UserDefaults`, so `drive/run.py` works unchanged.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Clones the app at the pin (or reuses `<app-dir>`), resets it, applies the patch and sets the
    SDK revision in `project.pbxproj`. Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile to copy into the checkout's `.revyl/config.yaml`.
- `scenario-kotlinconf.json`
  - : `kotlinconf-v1` for `drive/run.py`: a 12 s launch wait, then 27 touch steps with 61.5 s of
    waits; the touches span about 87 s and the recording about 107 s.
- `screens-kotlinconf.json`
  - : Screen anchors for `score_run.py`.

## Description

### Build

```bash
eval/apps/kotlinconf/apply.sh ~/kotlinconf
revyl app create --name otel-replay-kotlinconf --platform ios --json
# copy revyl.yaml to ~/kotlinconf/.revyl/config.yaml, set project.id (any UUID) and app_id
revyl -C ~/kotlinconf build --build-profile replay --platform ios --json
```

Nothing runs on Linux before the upload. The Xcode target's first build phase, "Compile Kotlin",
runs `./gradlew :app:shared:embedAndSignAppleFrameworkForXcode`, which builds the shared Kotlin/Native
framework (Compose Multiplatform 1.11.0-beta03, Kotlin 2.4.0-Beta2) and needs JDK 21. Revyl's iOS
images ship no JDK, so `setup_commands` downloads Temurin 21.0.13.1 for arm64 macOS, checks its
SHA-256 and unpacks it to `~/jdk-21`; the build command exports `JAVA_HOME`, which `xcodebuild`
passes to the script phase. The JDK, the Gradle distribution and dependency caches and
Kotlin/Native's `~/.konan` toolchain are a configured cache. The first build, cold, took 8 min 36 s
on `ios-macos-26-xcode-26.6` and succeeded on the first attempt (build version `561a8f79`).

- The image is the iOS 26 SDK: upstream CI builds with Xcode 26.2, and Kotlin 2.4.0-Beta2 predates
  Xcode 27.
- `-destination 'generic/platform=iOS Simulator' ARCHS=arm64`, not `-sdk iphonesimulator`, as in
  upstream CI's `-arch arm64`; the Gradle task reads the platform and architecture from Xcode's
  environment.
- `CODE_SIGN_IDENTITY=-` signs ad hoc instead of leaving the app unsigned, and clears the manual
  team and profile, which apply only to device builds.

### Scenario

`kotlinconf-v1` on the iPhone 18 Pro Max (440 × 956 pt). Each session is a fresh install with no
account; the app has none. The production backend (`kotlinconf-app-prod.labs.jb.gg`) serves the
2026 conference, which ended in May 2026, so the schedule, speakers and awards are fixed content.

1. Launch into the privacy notice and tap Reject, so the app never posts the device ID to the
   backend's `/sign` endpoint; the schedule is public either way.
2. On the notifications screen, turn both switches off, so "Let's get started!" asks for no
   permission, and tap it.
3. Schedule: scroll Workshop Day, pick May 21 (the list scrolls to Conference Day 1), scroll it and
   open "A tale of the Gradle DSLs".
4. Session: scroll, expand the room's floor-plan map, then go back.
5. Speakers: scroll, open Anton Arhipov, scroll his page and go back.
6. Golden Kodee awards: scroll the purple gradient page.
7. Map: switch to First floor, zoom in with +, pan left.
8. Info, Settings: switch the colour theme to Dark and back to System, then go back.

Scrolls are 500 ms flings. The steps after a fling wait 3.5 to 4 s, because a tap during the fling
only stops it: in the probe, the speaker tap 2.5 s after the speakers fling stopped the list instead
of opening the speaker. No step taps a "How was the talk?" vote face or a bookmark.

### Known gaps

From the `kotlinconf-v1` n = 3 run (`kcf01` to `kcf03`, seed 49673, SDK `c614f6f2`, V1 viewer),
largest first. All have one cause: the SDK sees one `UIHostingController` whose only view is the
Compose Multiplatform Metal view, so every record is a single white 440 × 956 pt rectangle, plus
touches. Replay draws nothing Compose draws: no text (text recall 0), no images, no shapes, no
screen changes (30 of 30 video changes missing in replay, screen agreement 0).

- The Golden Kodee page, a full-screen purple gradient, replays white: pixel diff p50 0.955.
- The Dark theme replays white: 0.94 for the 3 s it shows.
- Speaker photos and the speaker list's avatars are missing: 0.25 on the speaker page, 0.16 on
  the list.
- All text is missing; the onboarding, schedule and session screens score 0.06 to 0.11 only
  because they are mostly white.
- Map content, its floor switch, zoom and pan are missing; the map scores 0.03 because it is thin
  lines on white.

Whole-frame pixel diff is a weak signal here: a blank white replay scores 0.093 (still) and 0.131
(motion) against a mostly white app. Text recall, screen agreement and missing-in-replay show the
gap; touches still align (25 to 26 of 27 matched), so the alignment holds.
## Compatibility

| Component | Version used |
| - | - |
| KotlinConf | 40.0.4 (72), `3fa62abd` |
| Compose Multiplatform | 1.11.0-beta03, Kotlin 2.4.0-Beta2 |
| JDK | Temurin 21.0.13.1+2 |
| Xcode | 26.6 (Revyl image `ios-macos-26-xcode-26.6`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
- [`../wonderous/README.md`](../wonderous/README.md), the Flutter app, the other single-Metal-view UI
