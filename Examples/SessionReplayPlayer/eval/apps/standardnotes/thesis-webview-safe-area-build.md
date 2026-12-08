# Safe-area thesis: Standard Notes build

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview-safe-area.md` on
`dev/session-replay-webview` (`a164e4db`), written before the first measured `san-*` run. It names
the build both Standard Notes arms use; nothing else about the thesis changes.

| Item | Value |
| --- | --- |
| Revyl app | `otel-replay-standardnotes`, `aeea8e2a-a9ea-4130-b2b8-f46774e15621` |
| Build version | `996086f7-58a3-4b4d-ac3b-8386ed3bc0a3` (`remote-ae466dd5`) |
| Build job | `ae466dd5-2db1-4e9e-8607-1280926813cc`, profile `replay`, image `ios-macos-26-xcode-26.6` |
| SDK revision | `a164e4db89026047dc84445ba7ec92028819671c` (`pin.json`, `sdk.patch`) |
| App | Standard Notes `@standardnotes/mobile@3.203.0`, `f64d5a4a1991d0e5d1c326c6131673ab4b72684c` |
| Web view switch | `SESSION_REPLAY_WEB_VIEWS=on` sets `capturesWebViews`; any other value leaves it off |
| Viewer embeds | `before` `1acf9728` (`dev/session-replay-viewer`), `after` `624d8424` (`dev/session-replay-viewer-webview`) |
| Eval code | `a164e4db`, `OMP_THREAD_LIMIT=1`; `score_run.py --screens screens-standardnotes.json` for every run |
| Probe | `sanp1` (arm `on`), excluded: `otel.safe-area` top 62, bottom 34; tour completed |
| Measured runs | `san-01`..`san-20`, `drive/batch.py --seed 49802 --workers 2`, `off=10`, `on=10` |
