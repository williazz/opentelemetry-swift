# Amperfy Music

**Amperfy Music**, a UIKit media app in the replay-fidelity eval, is the open-source Subsonic and
Ampache client ([BLeeEZ/amperfy](https://github.com/BLeeEZ/amperfy), GPL-3.0-or-later) published
on the App Store as [Amperfy Music](https://apps.apple.com/us/app/amperfy-music/id1530145038). It is
image-heavy: collection-view album grids, table-view artist and track lists with artwork, a popup
now-playing player with full-size artwork, a dominant-colour gradient and a seek slider, a SwiftUI
settings sheet and iOS 26 Liquid Glass bars. It needs a music server; the tour signs in to
Navidrome's public demo server (`https://demo.navidrome.org`, user `demo`, password `demo`).

```mermaid
flowchart LR
  P[pin.json] --> A[apply.sh]
  S[sdk.patch] --> A
  A --> C[Amperfy checkout + SDK]
  C -->|revyl build, profile from revyl.yaml| B[simulator .app]
  B -->|drive/run.py + scenario-amperfy.json| R[run dir]
  R -->|score_run.py + screens-amperfy.json| E[eval/summary.json]
```

## Files

- `pin.json`
  - : The app repository, the App Store release tag `v2.1.1` and its commit, the App Store URL, the
    license, the architecture, and the SDK revision and its base.
- `sdk.patch`
  - : `git diff` against the pinned commit. It adds the fork as a Swift package pinned by revision
    (products `OpenTelemetryApi`, `OpenTelemetrySdk`, `OpenTelemetryProtocolExporterHTTP`,
    `Sessions`, `SessionReplay`) to the `Amperfy` app target, the resolved pins in
    `Package.resolved`, and a `ReplayTelemetry` enum in `Amperfy/AppDelegate.swift` that starts
    replay first in `application(_:didFinishLaunchingWithOptions:)`, configured like
    `Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift`: `OTEL_EXPORTER_OTLP_ENDPOINT`,
    `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES` and
    `SESSION_REPLAY_TOUCHES` come from the environment, then launch-argument `UserDefaults`.
- `apply.sh <app-dir> [<sdk-revision>]`
  - : Clones the app at the pin (or reuses `<app-dir>`), resets the files the patch touches,
    applies it and sets the SDK revision in `project.pbxproj` and `Package.resolved`. Rerunning it
    is safe.
- `revyl.yaml`
  - : The `replay` build profile for the checkout's `.revyl/config.yaml`.
- `scenario-amperfy.json`, `screens-amperfy.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors.

## Build

```bash
eval/apps/amperfy/apply.sh ~/.capy/work/apps/amperfy
revyl app create --name otel-replay-amperfy --platform ios --json
cd ~/.capy/work/apps/amperfy && revyl init -y   # writes .revyl/config.yaml with project.id
# replace its build section with revyl.yaml's, app_id filled in
revyl -C ~/.capy/work/apps/amperfy build --build-profile replay --platform ios --json
```

The profile builds Release for the simulator on Revyl's `ios-macos-26-xcode-26.6` image, signed to
run locally (`CODE_SIGN_IDENTITY=-`), with derived data outside the checkout. It passes
`-destination 'generic/platform=iOS Simulator'` and no `-sdk`. No Linux-side preparation is needed.
The first attempt succeeded in 1 min 57 s (82 % of compilation-cache lookups reused), build version
`2973a3f6`.

## Scenario

`amperfy-v3`, 32 steps over about 114 s of waits (about 165 s on a device with command latency) on
an iPhone 18 Pro Max (440 × 956 pt): a launch wait, 3 typed fields, 22 taps and 6 swipes.

Every tour films the same loaded artwork. Artwork loads lazily, so before v3 a tour filmed the
player's blue-note placeholder or the loaded cover depending on download timing, and the same build
scored 1.9 % or 21 % on the player. The scenario's `EVAL_PRELOAD_ARTWORK=on` makes `sdk.patch`'s
hook in `SyncVC` queue every album's artwork, in the grid's order, for download when the first
sync ends; queuing the whole library's artwork instead (songs too, two downloads at a time) left
covers the grid needed waiting behind it for over 20 s. The album
grid's first four covers and the full-screen player's cover must show artwork, not a placeholder,
on the device screenshot (`expect.art` in `drive/run.py`), or the tour is broken and toured again.

1. Launch on the login screen (12 s), type the server URL, `demo` and `demo`, and log in with the
   keyboard's return key.
2. Wait 40 s on the initial library sync (genres, artists, 50 albums, 43 playlists).
3. Close the Synchronization and Notifications popups and deny the system notification prompt.
4. Open Library, then Albums; the first four covers must have loaded.
5. Scroll the album grid down and back, open `8-bit lagerfeuer` (its title must show), play its
   first track, open the full-screen player from the mini player (its cover must have loaded) and
   swipe it down.
6. Back to Library; open Artists and scroll it.
7. Search `Chillhop`, open the Chillhop Music artist result, back, close search.
8. Open Settings from the account menu, push Player, Stream & Scrobble, scroll it, back, and swipe
   the sheet down.

The server is shared and public, so nothing on it is changed: no playlists, ratings or favourites.
Playing a track a few seconds sends only Subsonic's now-playing call (`scrobble` with
`submission=false`); a full scrobble needs half the track or 4 min. The demo library is fixed, so
album, artist and track names are stable anchors (50 albums, all with cover art, on 2026-12-16).
The Home tab's Random rows change per run, so the tour no longer swipes them.

The demo server is slow under load: a single session syncs in about 5 s, but three parallel
sessions took over 60 s, and every later tap then landed on the sync screen. Run this scenario with
`--workers 1`.

## Known gaps

Measured on three runs at SDK `c614f6f2` (`ampb01`, `ampc01`, `ampc02`).

- **The full-screen player's backdrop is missing.** Video shows the artwork's dominant-colour
  gradient behind the player; replay shows the album screen through it, so the player phase has a
  still pixel diff of 0.23–0.42 against 0.02–0.09 for list screens.
- **The login screen's glass card draws as an opaque grey image.** The card's blurred, animated
  network illustration renders unblurred and grey over the fields, and the Login button has no
  label or blue fill.
- **The account context menu has no platter.** Its Add Account and Settings rows draw straight
  over the Library list, whose hidden large title shows through, and the menu is missing for its
  first half second.
- The Synchronization popup's icon draws oversized, spilling outside its badge, and the message
  loses its last line.
- Pushes (Library → Albums → album) and the player's presentation crossfade instead of sliding;
  motion pixel diff is about 0.13 against 0.07 still.
- The Search screen shows a stale "Search" large title the video hides.
- The keyboard and the notification permission alert are out of process, as expected: the keyboard
  draws as a placeholder and the alert not at all.
- Audio never advances on the Revyl simulator (the player stays at 0:00), so the seek slider's
  progress is not exercised.

## Compatibility

| Component | Version used |
| - | - |
| Amperfy | `v2.1.1`, `c165a7a8` (App Store 2.1.1) |
| Xcode | 26.6 (Revyl image `ios-macos-26-xcode-26.6`) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |
| Server | Navidrome 0.65.0 public demo |

## Related

- [`../../README.md`](../../README.md), the eval harness
- [`../../../drive/run.py`](../../../drive/run.py)
- [`../wikipedia/README.md`](../wikipedia/README.md), whose `ReplayTelemetry` this app reuses
