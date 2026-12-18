# Swiftfin (AVPlayer)

**Swiftfin (AVPlayer)**, the AVPlayer video app in the replay gap eval, is the same Jellyfin client
as `eval/apps/swiftfin` ([jellyfin/Swiftfin](https://github.com/jellyfin/Swiftfin), MPL-2.0,
[App Store](https://apps.apple.com/us/app/swiftfin/id1604098728)) with its second player engine
selected. Swiftfin 1.7.1 ships two engines, MPV (the default) and AVPlayer, chosen per user in
Settings › Advanced › Video player › Player
([`VideoPlayerSettingsView.swift`](https://github.com/jellyfin/Swiftfin/blob/e1f78c656c0284f11a7d35a14bd8bbf3072cd718/Shared/Views/SettingsView/VideoPlayerSettingsView.swift#L128),
"`PlatformPicker(L10n.player, selection: $mediaPlayerType)`"). The AVPlayer engine draws video
into an `AVPlayerLayer`
([`AVMediaPlayer.swift`](https://github.com/jellyfin/Swiftfin/blob/e1f78c656c0284f11a7d35a14bd8bbf3072cd718/Shared/Objects/MediaPlayerManager/Players/AVMediaPlayer.swift#L87),
"`playerLayer = AVPlayerLayer(player: player)`") under Swiftfin's own overlay, full screen. The
tour signs in to Jellyfin's public stable demo server (`https://demo.jellyfin.org/stable`, user
`demo`, empty password), as `swiftfin-v1` does; no account is created.

```mermaid
flowchart LR
  P[pin.json]:::y -->|apply.sh| C[Swiftfin checkout + sdk.patch]:::b
  C -->|revyl build, revyl.yaml| B[Revyl build version]:::b
  B -->|run.py --scenario scenario-swiftfin-avplayer.json| R[run dir]:::y
  R -->|score_run.py --screens screens-swiftfin-avplayer.json| S[eval/summary.json]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Files

- `pin.json`, `sdk.patch`, `apply.sh`, `revyl.yaml`
  - : Byte-for-byte copies of `eval/apps/swiftfin`'s, except `pin.json`'s architecture line and a
    three-line header on `revyl.yaml`. The engine is a run-time setting, so one build serves both
    scenarios; reuse an existing `otel-replay-swiftfin` build version at the same SDK revision.
- `scenario-swiftfin-avplayer.json`, `screens-swiftfin-avplayer.json`
  - : The `drive/run.py` scenario and the `score_run.py` screen anchors. The taps were checked on
    a Revyl iPhone 18 Pro Max (iOS 27.0) against the accessibility hierarchy and the recordings.
    The screens file is `screens-swiftfin.json` with the search screen dropped and three settings
    screens added.

## Build

Same as `eval/apps/swiftfin`:

```bash
eval/apps/swiftfin-avplayer/apply.sh ~/.capy/work/apps/swiftfin
# copy revyl.yaml to ~/.capy/work/apps/swiftfin/.revyl/config.yaml and fill in project.id and app_id
revyl -C ~/.capy/work/apps/swiftfin build --build-profile replay --platform ios --json
```

## Scenario

`swiftfin-avplayer-v2`, 29 steps over about 100 s of waits plus action time (about 3 min per run
with session start and download) on an iPhone 18 Pro Max (440 × 956 pt).

1. Connect to the demo server and sign in as `demo`, as in `swiftfin-v1`.
2. Open Settings from Home's bar button, then Advanced, Video player, the Player menu, and pick
   AVPlayer. Back out twice and close the Settings sheet with its Close button.
3. Swipe the home row, then open Media › Movies and tap the third tile in the first row,
   `Caminandes: Llama Drama`. The tour clears that film's resume position before launch.
   It checks the title or synopsis and a detail-page heading before tapping Play, then waits
   20 s for the stream to load and play.
4. Show the controls, pause, hide the controls and hold 6 s on the paused frame (a still video
   surface), then resume for 16 s, long enough for the picture to change even during the opening
   credits.
5. Close the player, return to Movies and scroll the grid.

Every demo movie is MP4 with H.264 video and AAC audio (checked 2026-12-08 through
`/Users/{id}/Items?Fields=MediaSources` as `demo`), which the AVPlayer profile direct-plays.
Swiftfin defaults to MPV and keeps the choice in the user's defaults suite, so every fresh install
switches again.

## Risks

- Other demo visitors can move Latest Movies by adding a Continue or Next Up row. The library
  grid avoids those rows. If the catalog changes or the detail page or player controls can't be
  verified, the tour stops as broken.
- The player screen is labelled only while its controls show (`Info`); with the controls hidden
  the frame carries only the film's own text and classifies as unknown.
