# VLC media player for iOS

**`eval/apps/vlc`**, part of the replay-fidelity eval, pins VLC for iOS and adds the
`SessionReplay` SDK to it, so `drive/run.py` and `score_run.py` can score replay on a published
UIKit media player: Objective-C and Swift view controllers, a page-view onboarding, segmented
library tabs, settings lists and a full-screen video player whose picture libvlc draws into its own
view, under auto-hiding controls, gestures and an options sheet.

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[VLC checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml: pod install, xcodebuild| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-vlc.json| R[run dir]:::y
  R -->|score_run.py --screens screens-vlc.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

The app is [VLC media player](https://apps.apple.com/us/app/vlc-media-player/id650377962) on the
App Store (3.7.4), built from [videolan/vlc-ios](https://github.com/videolan/vlc-ios) at tag
`3.7.4`. It is dual-licensed: "This software is bi-licensed under the GPLv2 (or later) and the
MPLv2" ([`COPYING`](https://github.com/videolan/vlc-ios/blob/45fe7aaf70f9c00734148e41089874f7c742de1e/COPYING)),
SPDX `GPL-2.0-or-later OR MPL-2.0`.

## Files

- `pin.json`
  - : The app repository, release tag and commit, the architecture, App Store URL, license, and
    the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by revision
    (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions`, `SessionReplay`) to the `VLC-iOS` target, raises that target's deployment target
    from 13.0 to 15.0 (the SDK's minimum), adds `Sources/App/iOS/ReplayTelemetry.swift` and calls
    it first in the Objective-C `-[VLCAppDelegate application:didFinishLaunchingWithOptions:]`
    through an `@objc(VLCReplayTelemetry)` bridge. The Swift file is the `ReplayTelemetry` of
    `../wikipedia/sdk.patch`: `OTEL_EXPORTER_OTLP_ENDPOINT`, `SESSION_REPLAY`,
    `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and `SESSION_REPLAY_TOUCHES` come from
    the environment, then launch-argument `UserDefaults`, so `drive/run.py` works unchanged.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Clones the app at the pin (or reuses `<app-dir>`), resets the files the patch touches,
    applies it and sets the SDK revision in `project.pbxproj`, the only place it lives: the app has
    no committed `Package.resolved`, so the runner resolves one and the build log prints it.
    Rerunning it is safe.
- `revyl.yaml`
  - : The `replay` build profile to copy into the checkout's `.revyl/config.yaml`.
- `scenario-vlc.json`
  - : `vlc-v1` for `drive/run.py`: 22 steps, 59 s of waits (about 80 s on a device with command latency), 21 touch steps.
- `screens-vlc.json`
  - : Screen anchors for `score_run.py`.

## Description

### Build

```bash
eval/apps/vlc/apply.sh ~/vlc
revyl app create --name otel-replay-vlc --platform ios --json
# copy revyl.yaml to ~/vlc/.revyl/config.yaml, add `project: {id: <uuid>}` at the top, set app_id
revyl -C ~/vlc build --build-profile replay --platform ios --json
```

Nothing runs on Linux before the upload. The runner runs `pod install` (CocoaPods resolves
`Podfile.lock`, including the `MobileVLCKit` 3.7.4 binary pod), then a Release simulator build of
the `VLC.xcworkspace` `VLC-iOS` scheme on Revyl's `ios-macos-26-xcode-27.1` image, which took
about 5 min on the second attempt (build version `a4f2cc1f`). Two settings on the `xcodebuild` line make the 2023-era pods
build with Xcode 27.1:

- `IPHONEOS_DEPLOYMENT_TARGET=15.0`: the pods declare targets from 4.3 to 12.0, which Xcode 27.1
  rejects (supported range 15.0 to 27.1). The first build attempt failed on exactly this.
- `ARCHS=arm64`: the Podfile's `post_install` sets `ARCHS = arm64 i386 x86_64` on the pods project.

Derived data goes to `$HOME`, outside the checkout, because the app's SwiftLint build phase lints
Swift files under the checkout. The product, `VLC for iOS.app`, is copied to `dist/VLC.app`.

### Scenario

`vlc-v1` on the iPhone 18 Pro Max (440 × 956 pt). Each session is a fresh install with an empty
media library and no account; nothing signs in to any cloud service.

1. Launch into the first-run onboarding sheet; swipe it two pages left, then tap Done.
2. Open the Audio tab and its Albums segment, then the Browse tab.
3. Open "Open Network Stream", type Apple's public HLS test stream
   (`img_bipbop_adv_example_fmp4/master.m3u8` on `devstreaming-cdn.apple.com`, 10 min) and play it
   for about 10 s.
4. Show the controls, open the Video Options sheet from the "…" button and close it, then drag the
   scrubber thumb right.
5. Swipe right across the video, VLC's skip gesture (+10 s, with an on-video badge).
6. Show the controls and close the player with ✕, back to Open Network Stream with the stream in
   its history.
7. Open Settings, scroll it down twice and back up once, and return to the Video tab.

The player hides its controls 4 s after the last touch (`VideoPlayerViewController.idleTimer`)
and a tap toggles them, so each control tap follows a "show controls" tap by under 2 s, and
"show controls" taps come at least 5 s after the previous touch. A tap on the scrubber track does
not seek; only a drag that starts on the thumb does.

### Known gaps

From the `vlc-v1` n = 3 run (seed 7341, SDK `c614f6f2`, V1 viewer), largest first:

- The video picture is missing. libvlc draws into its own output view, which replay leaves black:
  the 440 × 248 pt video band is black through the whole player phase, about 37 % of the run.
  The player phase's pixel diff p50 is 0.27; every other screen is between 0.03 and 0.06.
- The out-of-process keyboard draws as a `keyboard` placeholder while the URL is typed.
- The player's dismissal and the Video Options sheet's presentation appear without their slide.
- The player controls lack the close, queue, cast, brightness and volume icons.
- Onboarding's Done pill has no label, its illustration is blurred, and the sheet's card edge and
  dimmed backdrop are missing.
- The URL field's text draws scrolled to its end and overflows the field's left edge.
- Template icons and chevrons are untinted (grey, not orange), the selected tab is untinted and
  settings switches are clipped at the right edge.
- File Servers lists the local network's SFTP hosts, which differ by device.

## Compatibility

| Component | Version used |
| - | - |
| VLC for iOS | `3.7.4`, `45fe7aaf` (MobileVLCKit 3.7.4) |
| Xcode | 27.1 (Revyl image `ios-macos-26-xcode-27.1`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
- [`../wikipedia/README.md`](../wikipedia/README.md), whose `ReplayTelemetry` this app reuses
