# Voyager build for the web view privacy thesis

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview-privacy.md`
(`dev/session-replay-webview-privacy` at `cb8e3976`), committed before Voyager's first measured run
(`wvpv-*`). It names the build and the embed; nothing else about the thesis changes.

| Field | Value |
| --- | --- |
| Revyl app | `otel-replay-voyager` (`43d2aef1-5431-49b5-943a-9235d1f8a614`) |
| Build version id | `f74cd74a-4bf5-44be-8126-9aa9a9359ea4` (`remote-d1385f22`) |
| Build job id | `d1385f22-a895-41d1-bbb3-749c1265d1c8`, profile `replay` |
| SDK revision | `39fdcd162ac4b4f4ca7151f065dc6fd9f8771530` (`dev/session-replay-webview-privacy-eval`; `pin.json`, `sdk.patch`) |
| App eval branch | `dev/session-replay-webview-privacy-eval-voyager`, from `dev/session-replay-webview-eval-voyager` (`28fac6b0`) |
| Scenario | `scenario-voyager.json` (`voyager-v1`) at `28fac6b0`, the safe-area rerun scenario |
| Viewer embed | `dev/session-replay-viewer` at `f5ba90940fcb94ab6ce0b18e64bb98ffee1b4c59`, rebuilt (`packages/core`, `web`, `element`); same for both arms |
| Eval code | `cb8e3976`, `OMP_THREAD_LIMIT=1`; `score_run.py --screens screens-voyager.json`; `live_frames.mjs --fps 30`; `motion_score.py --viewer frames`; `web_privacy_check.py` |
| Probe | none |

Arms, both with run.py `--arm private` (`SESSION_REPLAY_TEXT_MASKING=all`, `SESSION_REPLAY_IMAGES=placeholder`)
and `SESSION_REPLAY_WEB_VIEWS=on`: `whole` adds `SESSION_REPLAY_WEB_KEEP_WHOLE=on`; `hidden` doesn't.

Measured runs: `wvpv-01`..`wvpv-10`, whole=5 and hidden=5 in `drive/batch.py`'s order for seed 49830,
one Revyl session at a time. A run fails when run.py exits non-zero or the run has no
`session.replay.web` record; failures are replaced from `wvpv-11` with the failed run's arm, at most 3.
