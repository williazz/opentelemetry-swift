# Safe-area rerun: Standard Notes build

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview-safe-area-rerun.md` on
`dev/session-replay-webview` (`b69e97f6`), written before the first measured `san2-*` run. It names
the build both Standard Notes arms use; nothing else about the rerun changes.

| Item | Value |
| --- | --- |
| Revyl app | `otel-replay-standardnotes`, `aeea8e2a-a9ea-4130-b2b8-f46774e15621` |
| Build version | `dd97949b-0878-4a8e-99b1-880103a7f080` (`remote-b4007c56`) |
| Build job | `b4007c56-1977-45d0-8994-d9b788762ca9`, profile `replay`, image `ios-macos-26-xcode-26.6` |
| SDK revision | `b69e97f652c42f2077120d1de0aebc9155d940bb` (`pin.json`, `sdk.patch`) |
| App | Standard Notes `@standardnotes/mobile@3.203.0`, `f64d5a4a1991d0e5d1c326c6131673ab4b72684c` |
| Web view switch | `SESSION_REPLAY_WEB_VIEWS=on` sets `capturesWebViews`; any other value leaves it off |
| Viewer embeds | `before` `1acf9728` (`dev/session-replay-viewer`), `after` `f020f81b` (`dev/session-replay-viewer-webview`) |
| Eval code | `b69e97f6`, `OMP_THREAD_LIMIT=1`; `score_run.py --screens screens-standardnotes.json` for every run |
| Probe | `sanp2` (arm `on`), excluded: `otel.safe-area` 2 reports, top 62, bottom 34; tour completed |
| Measured runs | `san2-01`..`san2-20`, `drive/batch.py --seed 49812 --workers 1`, `off=10`, `on=10` |
