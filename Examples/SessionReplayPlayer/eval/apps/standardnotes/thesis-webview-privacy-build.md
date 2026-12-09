# Standard Notes build for the web view privacy thesis

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview-privacy.md`
(`dev/session-replay-webview-privacy` at `cb8e3976`), committed before Standard Notes' first measured
run (`wvps-*`). It names the build and the embed; nothing else about the thesis changes.

| Field | Value |
| --- | --- |
| Revyl app | `otel-replay-standardnotes` (`aeea8e2a-a9ea-4130-b2b8-f46774e15621`) |
| Build version id | `2e15c8f6-05a8-4028-89e3-4165da23da90` |
| Build job id | `758398b4-9b52-4a6d-9373-2665789fc433`, profile `replay`, image `ios-macos-26-xcode-26.6` |
| SDK revision | `39fdcd162ac4b4f4ca7151f065dc6fd9f8771530` (`dev/session-replay-webview-privacy-eval`; `pin.json`, `sdk.patch`) |
| App | Standard Notes `@standardnotes/mobile@3.203.0`, `f64d5a4a1991d0e5d1c326c6131673ab4b72684c` |
| App eval branch | `dev/session-replay-webview-privacy-eval-standardnotes`, from `dev/session-replay-webview-eval-standardnotes` (`357dd8f3`) |
| Scenario | `standardnotes-v1`, `scenario-standardnotes.json` at `357dd8f3` (the animations round 2 scenario) |
| Viewer embed | `dev/session-replay-viewer` at `f5ba90940fcb94ab6ce0b18e64bb98ffee1b4c59`, rebuilt (`packages/core`, `web`, `element`); same for both arms |
| Eval code | `cb8e3976`, `OMP_THREAD_LIMIT=1`; `score_run.py --screens screens-standardnotes.json`; `live_frames.mjs --fps 30`; `motion_score.py --viewer frames`; `web_privacy_check.py` |
| Probe | none |

Arms, both with run.py `--arm private` (`SESSION_REPLAY_TEXT_MASKING=all`, `SESSION_REPLAY_IMAGES=placeholder`)
and `SESSION_REPLAY_WEB_VIEWS=on`: `whole` adds `SESSION_REPLAY_WEB_KEEP_WHOLE=on`; `hidden` doesn't.

Measured runs: `wvps-01`..`wvps-10`, whole=5 and hidden=5 in `drive/batch.py`'s order for seed 49830,
one Revyl session at a time. A run fails when run.py exits non-zero or the run has no
`session.replay.web` record; failures are replaced from `wvps-11` with the failed run's arm, at most 3.
