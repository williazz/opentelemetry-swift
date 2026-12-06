# Fixtures

Real captures from HackerNewsDemo's Replay Lab on a Revyl iOS simulator (iPhone 18 Pro Max, iOS 27.0), build version `0d68b214-1b02-4e12-b2db-5cd297905b73` of [`7f25206d`](https://github.com/williazz/opentelemetry-swift/commit/7f25206d), driven by [`Examples/SessionReplayPlayer/drive/run.py`](../../../Examples/SessionReplayPlayer/drive/run.py) with `scenario.json` (tour-v1) on 2026-12-06. The app exported OTLP/HTTP protobuf to a local receiver, which kept each request both as JSON and as raw protobuf.

| File | Run | Masking | Revyl session | Event names |
| --- | --- | --- | --- | --- |
| `replay-lab.session.json.gz` | v1-shown | text and images shown | [1b53872d](https://app.revyl.ai/sessions/1b53872d-7df8-468c-86be-e8faaff836f7) | `app.replay.*` |
| `replay-lab-masked.session.json.gz` | v1-private | SDK defaults: text masked, image placeholders | [35c651bd](https://app.revyl.ai/sessions/35c651bd-04ff-4ecd-a37a-b8d449b099a8) | `app.replay.*` |
| `otlp/replay-lab-app-replay.otlp.jsonl.gz` | v1-shown | as above | as above | `app.replay.*` |
| `otlp/replay-lab-masked-app-replay.otlp.pb.gz` | v1-private | as above | as above | `app.replay.*` |

The session files were made with `otel-session-replay export` from the OTLP files. `replay-lab.recording.json` maps the v1-shown replay onto its Revyl recording: `videoStartEpochMs` is the app-clock time of the recording's first frame, from 19 of 20 touch-downs matched to Revyl's action times, minus the recording's measured pixel delay.
