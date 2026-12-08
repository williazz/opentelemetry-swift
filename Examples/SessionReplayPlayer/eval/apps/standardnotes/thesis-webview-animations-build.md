# Web animations thesis: Standard Notes build

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview-animations.md` on
`dev/session-replay-webview` (`600a036f`), written before the first measured `sanw-*` run. It names
the build the batch uses; nothing else about the thesis changes.

| Item | Value |
| --- | --- |
| Revyl app | `otel-replay-standardnotes`, `aeea8e2a-a9ea-4130-b2b8-f46774e15621` |
| Build version | `b5d706d5-a629-457b-b0ae-2aaa3ef7bc88` (`remote-4c1a0aed`) |
| Build job | `4c1a0aed-c2ce-433a-a4a3-add4fab3ad9b`, profile `replay`, image `ios-macos-26-xcode-26.6` |
| SDK revision | `600a036fc8f2c2a0ceb887a1a3ab964a3e6786a1` (`pin.json`, `sdk.patch`) |
| App | Standard Notes `@standardnotes/mobile@3.203.0`, `f64d5a4a1991d0e5d1c326c6131673ab4b72684c` |
| Launch setting | `SESSION_REPLAY_WEB_VIEWS=on` |
| Viewer embeds | `before` `cf55b486` (`dev/session-replay-viewer`), `after` `e15800b3` (`dev/session-replay-viewer-webview`) |
| Eval code | `600a036f`, `OMP_THREAD_LIMIT=1`; `score_run.py --screens screens-standardnotes.json` |
| Probe | `sanwp1`, excluded: Account backdrop 0 → 0.6 at 4.5 s and Quick settings backdrop 0 → 0.6 at 55.1 s recorded; both dim in `e15800b3` |
| Measured runs | `sanw-01`..`sanw-10`, seed 49814, one Revyl session at a time; failures replaced from `sanw-11` up to `sanw-14` |
