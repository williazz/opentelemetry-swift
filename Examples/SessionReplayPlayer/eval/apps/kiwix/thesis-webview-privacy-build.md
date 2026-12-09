# Kiwix build for the web view privacy thesis

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview-privacy.md`
(`dev/session-replay-webview-privacy` at `cb8e3976`), committed before Kiwix's first measured run
(`wvpk-*`). It names the build and the embed; nothing else about the thesis changes.

| Field | Value |
| --- | --- |
| Revyl app | `otel-replay-kiwix` (`0003ab0c-3ceb-455d-ae91-8c0bbde33b1c`) |
| Build version id | `2f800112-5860-4b34-b846-1287689d2892` |
| Build job id | `ab407a01-7943-4b4b-bc88-5f808ae34f3f`, profile `replay` |
| SDK revision | `39fdcd162ac4b4f4ca7151f065dc6fd9f8771530` (`dev/session-replay-webview-privacy-eval`; `pin.json`, `sdk.patch`) |
| App eval branch | `dev/session-replay-webview-privacy-eval-kiwix`, from `dev/session-replay-webview-eval-kiwix` (`fabbc018`) |
| Scenario | `kiwix-v2`, `scenario-kiwix.json` at `fabbc018` |
| Viewer embed | `dev/session-replay-viewer` at `f5ba90940fcb94ab6ce0b18e64bb98ffee1b4c59`, rebuilt (`packages/core`, `web`, `element`); same for both arms |
| Asset store | the scheme-asset rounds' store (`asset_store.py --zim`), passed to `live_frames.mjs --assets` for both arms |
| Eval code | `cb8e3976`, `OMP_THREAD_LIMIT=1`; `score_run.py --screens screens-kiwix.json`; `live_frames.mjs --fps 30`; `motion_score.py --viewer frames`; `web_privacy_check.py` |
| Probe | none |

Arms, both with run.py `--arm private` (`SESSION_REPLAY_TEXT_MASKING=all`, `SESSION_REPLAY_IMAGES=placeholder`)
and `SESSION_REPLAY_WEB_VIEWS=on`: `whole` adds `SESSION_REPLAY_WEB_KEEP_WHOLE=on`; `hidden` doesn't.

Measured runs: `wvpk-01`..`wvpk-10`, whole=5 and hidden=5 in `drive/batch.py`'s order for seed 49830,
one Revyl session at a time. A run fails when run.py exits non-zero, the run has no
`session.replay.web` record, or no `zim://` page is recorded (the empty-Library fault); failures are
replaced from `wvpk-11` with the failed run's arm, at most 3.
