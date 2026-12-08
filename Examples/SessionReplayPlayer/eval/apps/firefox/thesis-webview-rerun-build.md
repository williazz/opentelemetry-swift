# Web view rerun: Firefox build

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview-rerun.md` on
`dev/session-replay-webview` (`f224fc1a`), written before the first measured `wvf2-*` run. It names
the build both Firefox arms use; nothing else about the rerun changes.

| Item | Value |
| --- | --- |
| Revyl app | `otel-replay-firefox`, `d6564e3f-46a3-4ba4-b689-f8d478eee098` |
| Build version | `a4c26bb0-038b-43b6-93db-9966957c2689` (`remote-05451036`) |
| Build job | `05451036-1190-476d-9a27-3409497680b9`, profile `replay`, image `ios-macos-26-xcode-27.1` |
| SDK revision | `f224fc1aec0e9374745ffc03eb49ba25a040dd56` (`pin.json`, `sdk.patch`) |
| App | Firefox for iOS `firefox-v162.0`, `3aa6b9aad14fe82925173f9b300326eaa6edc07b` |
| Web view switch | `SESSION_REPLAY_WEB_VIEWS=on` sets `capturesWebViews`; any other value leaves it off |
| Viewer | `dev/session-replay-viewer-webview` at `3946fc21`, as in the original thesis |
| Eval code | `f224fc1a`, Tesseract with `OMP_THREAD_LIMIT=1` |
| Probe | `ffp2-01` (arm `on`), excluded from results |
| Measured runs | `wvf2-01`..`wvf2-20`, `drive/batch.py --seed 49784 --workers 2`, `off=10`, `on=10` |
