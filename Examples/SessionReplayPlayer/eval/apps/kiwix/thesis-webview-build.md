# Kiwix build for the scheme-asset thesis

Addendum to `Sources/Instrumentation/SessionReplay/docs/eval/thesis-webview-scheme-assets.md`
(`dev/session-replay-webview-assets` at `28e0418a`), committed before the first measured run
(`kwa-01`). Nothing else about the design changes.

| Field | Value |
| --- | --- |
| Revyl app | `otel-replay-kiwix` (`0003ab0c-3ceb-455d-ae91-8c0bbde33b1c`) |
| Build version id | `9ec56308-fed0-4b12-8bfd-fb35860c415d` |
| Build job id | `2262ca99-5641-4c66-9bc9-95641dec746d` |
| SDK revision | `28e0418a93f5f127b2f7ca395dd36d94f0a392f9`: the thesis's `26097c84` plus eval-only changes (`live_frames.mjs --assets`, `score_two_viewers.sh` arguments, `e2e/live-sync.mjs`, the thesis); no file under `Sources/` differs |
| App changes | `sdk.patch` sets `capturesWebViews: setting("SESSION_REPLAY_WEB_VIEWS") == "on"`; launched with `SESSION_REPLAY_WEB_VIEWS=on`, `SESSION_REPLAY_IMAGES=content` |
| Asset store | 627 entries, built by `asset_store.py --zim` at `5d135883` on `dev/session-replay-webview-asset-store` (the thesis's `bd82c354` plus a libzim requirement and a ZIM download name) from `wikipedia_en_ray-charles_maxi_2026-10.zim` (uuid f215c060) |
| Viewer embed | `web/session-replay/embed/` at `4483b30a` (`dev/session-replay-viewer-webview-assets`), both arms |
| Probe | `kwap1` (excluded): 384 `otel.asset` events, 145 unique hashes, all 145 in the store; the store-backed replay shows the main page's image grid and the infobox photos where the storeless replay shows broken tiles |

Batch: `drive/batch.py --scenario eval/apps/kiwix/scenario-kiwix.json
--define kwa=9ec56308-fed0-4b12-8bfd-fb35860c415d,replay,SESSION_REPLAY_WEB_VIEWS=on
--cell kwa=10 --seed 49821 --workers 1 --prefix kwa-`, one Revyl session at a time.
