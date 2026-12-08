# Web view thesis: Firefox build

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview.md` on
`dev/session-replay-webview` (`8cd85156`), written before the first measured `wvf*` run. It names
the build both Firefox arms use; nothing else about the thesis changes.

| Item | Value |
| --- | --- |
| Revyl app | `otel-replay-firefox`, `d6564e3f-46a3-4ba4-b689-f8d478eee098` |
| Build version | `4eba5dea-4202-4106-804d-3e65fe700714` (`remote-d9dfb654`) |
| Build job | `d9dfb654-f39c-4b50-9789-3247e6d1e793`, profile `replay`, image `ios-macos-26-xcode-27.1` |
| SDK revision | `fbc80e798ea8831fa597d2f7f6160dbdfe2a8310` (`pin.json`, `sdk.patch`) |
| App | Firefox for iOS `firefox-v162.0`, `3aa6b9aad14fe82925173f9b300326eaa6edc07b` |
| Web view switch | `SESSION_REPLAY_WEB_VIEWS=on` sets `capturesWebViews`; any other value leaves it off |
| Probe | `ffp01` (arm `on`), excluded from results |
| Measured runs | `wvf*`, `drive/batch.py --seed 49685 --workers 2`, `off=10`, `on=10` |
