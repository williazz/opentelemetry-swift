# Web animations round 2 thesis: Standard Notes build

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview-animations-2.md` on
`dev/session-replay-webview` (`807ba12f`), written before the first measured `sanw2-*` run. It names
the build the batch uses; nothing else about the thesis changes.

| Item | Value |
| --- | --- |
| Revyl app | `otel-replay-standardnotes`, `aeea8e2a-a9ea-4130-b2b8-f46774e15621` |
| Build version | `ce5e176e-31c7-4ac5-8600-94d5c7a017db` (`remote-aa7b5f3b`) |
| Build job | `aa7b5f3b-982d-4c0e-b335-41a4943cde0b`, profile `replay`, image `ios-macos-26-xcode-26.6` |
| SDK revision | `807ba12f2aab1cdb44b49001e966797acf4c094d` (`pin.json`, `sdk.patch`) |
| App | Standard Notes `@standardnotes/mobile@3.203.0`, `f64d5a4a1991d0e5d1c326c6131673ab4b72684c` |
| Launch setting | `SESSION_REPLAY_WEB_VIEWS=on` |
| Viewer embeds | `before` `cf55b486` (`dev/session-replay-viewer`), `after` `e1a183db` (`dev/session-replay-viewer-webview`) |
| Eval code | `807ba12f`, `OMP_THREAD_LIMIT=1`; `score_run.py --screens screens-standardnotes.json`; `animate_bytes.py` |
| Probe | `sanw2p1`, excluded: every `otel.animate` event carries an `a` list (44 events, 50 calls); Account and Quick settings backdrops dim in `e1a183db`; share 0.020 |
| Measured runs | `sanw2-01`..`sanw2-10`, seed 49815, one Revyl session at a time; failures replaced from `sanw2-11` up to `sanw2-14` |
