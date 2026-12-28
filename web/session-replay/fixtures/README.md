# Fixtures

Real captures from HackerNewsDemo's Replay Lab on a Revyl iOS simulator (iPhone 18 Pro Max, iOS 27.0), driven by [`Examples/SessionReplayPlayer/drive/run.py`](../../../Examples/SessionReplayPlayer/drive/run.py) with `scenario.json` (tour-v1) on 2026-12-06. The app exported OTLP/HTTP protobuf to a local receiver, which kept each request both as JSON and as raw protobuf. Text and images are masked exactly as the app captured them.

| File | Run | Build | Masking | Revyl session | Event names |
| --- | --- | --- | --- | --- | --- |
| `replay-lab.session.json.gz` | v2-shown | [`aba1ea75`](https://github.com/williazz/opentelemetry-swift/commit/aba1ea75), version `b10e7e6c` | text and images shown, touches on | [fbff393d](https://app.revyl.ai/sessions/fbff393d-5ffe-418e-af96-b9428534c6da) | `session.replay.*`, `app.screen.click` |
| `replay-lab-masked.session.json.gz` | v2-private | as above | SDK defaults: text masked, image placeholders | [defbafe2](https://app.revyl.ai/sessions/defbafe2-b2db-4e77-8b7d-802b52a16396) | as above |
| `otlp/replay-lab-session-replay.otlp.jsonl.gz` | v2-shown | as above | as above | as above | as above |
| `otlp/replay-lab-masked-session-replay.otlp.pb.gz` | v2-private | as above | as above | as above | as above |
| `otlp/replay-lab-app-replay.otlp.jsonl.gz` | v1-shown | [`7f25206d`](https://github.com/williazz/opentelemetry-swift/commit/7f25206d), version `0d68b214` | text and images shown | [1b53872d](https://app.revyl.ai/sessions/1b53872d-7df8-468c-86be-e8faaff836f7) | `app.replay.*` |
| `otlp/replay-lab-masked-app-replay.otlp.pb.gz` | v1-private | as above | SDK defaults | [35c651bd](https://app.revyl.ai/sessions/35c651bd-04ff-4ecd-a37a-b8d449b099a8) | `app.replay.*` |

`.otlp.jsonl.gz` files hold one `ExportLogsServiceRequest` per line; `.otlp.pb.gz` files hold the binary requests, each prefixed by its length as a 4-byte big-endian integer. The session files were made from them with `otel-session-replay export`. The OTLP files keep the simulator's resource attributes as sent, including its throwaway `device.id`.

`replay-lab.recording.json` maps the v2-shown replay onto its Revyl recording. `videoStartEpochMs` is the app-clock time of the recording's first frame: 19 of 20 touch-downs matched to Revyl's action times within 30 ms, minus the recording's measured 1,028 ms pixel delay, by the eval's `match_touch_offset` and `estimate_video_latency`.

## `sync/`

A synthetic session for the live sync check in [`e2e/sync.spec.ts`](../e2e/sync.spec.ts). `logs.jsonl` holds 600 full snapshots over 60 s, one every 100 ms from epoch 1,765,000,000,000 ms, each filling the screen with a colour that encodes its index. `recording.webm` is the same session rendered at 30 fps, starting 500 ms before the first record (`runs.json` sets `videoStartEpochMs`). Reading both colours on each presented frame gives the replay's and the recording's times directly. Both files come from `Examples/SessionReplayPlayer/e2e/make-sync-fixture.mjs` on `dev/session-replay`.
