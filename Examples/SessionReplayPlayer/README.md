# Session replay player

The player rebuilds frames from `session.replay.*` OpenTelemetry log records, exported as OTLP JSON requests, one per line. It has no dependency on the SDK; see the [SessionReplay README](../../Sources/Instrumentation/SessionReplay/README.md) for the record format.

| File | What it does |
| --- | --- |
| `index.html` | Plays a logs file in the browser, with a session picker, scrubber, frame list and cost figures. |
| `compare.html` | Plays a screen recording beside the replay rebuilt from the same session, on one clock. |
| `motion.html` | Plays each scenario step's motion, filtered by class, beside V0 step, the V1 tween and V1 with its motion models, with each one's progress error and held share from `eval/motion_audit.py`. `demo/build_motion.py` writes its `data/motion.json`. |
| `render.js` | Writes PNG frames from a logs file, for diffs and CI. |
| `otlp_receiver.py` | An OTLP/HTTP logs receiver that writes each request to `<run>/logs.jsonl`. |
| `drive/`, `eval/` | Drives the HackerNewsDemo app on a Revyl simulator and scores the replay against its recording ([eval README](eval/README.md)). |
| `demo/build_demo.py` | Builds a static demo site from scored eval runs. |

## Play a logs file

Serve the directory over HTTP, then open `index.html` and drop a file on it, or name one with `src`:

```bash
cd Examples/SessionReplayPlayer
npx --yes http-server@14.1.1 . -p 8765 -c-1
# http://localhost:8765/index.html?src=eval/fixtures/synthetic/logs.jsonl
```

`session=<id prefix>` preselects a session; otherwise the latest is shown.

## Compare a replay with its recording

`compare.html` takes either one run, `?logs=<logs.jsonl>&video=<mp4>&start=<epoch ms>`, or a manifest, `?manifest=<runs.json>`, listing runs as `{id, label, about, sessionId, logs, video, videoStartEpochMs}`; `run=<id>` selects one. `videoStartEpochMs` is the app-clock time of the recording's first frame. The eval measures it from touch-downs and video latency and writes it as `alignment.aligned_video_start_epoch_ms` in `eval/summary.json`. The page draws the replay at the media time of each frame the video presents (`requestVideoFrameCallback`), so play, seek, speed and stalls drive both sides, and its drift readout shows replay time minus video time.

The synthetic fixture shows it without a device run:

```
http://localhost:8765/compare.html?logs=eval/fixtures/synthetic/logs.jsonl&video=eval/fixtures/synthetic/recording.mp4&start=1764999999000
```

## Check live sync

`npm run test:sync` plays `h2h.html` and `compare.html` in headless Chromium and WebKit on a synthetic session whose every record and video frame carries a colour code, and fails when the replay drifts from the presented frame. It checks each page's own view, and the recording-beside-replay view both pages open from a before/after manifest (`e2e/fixtures/sync/holes.json`). [Time sync](eval/README.md#primary-metrics) explains the metrics and the bar. `h2h.html` imports the V1 renderer from `v1/`, the `packages/core` build of `dev/session-replay-viewer`; CI builds it there. The recording-beside-replay view (`pair-view.js`), which `h2h.html` and `compare.html` open from `data/holes.json`, uses it too. It plays the replay in `<otel-session-replay>` from `v1/otel-session-replay.js`, the element's embed build, which CI copies there. The recording sits in the element's `beside` slot, so the element's control bar plays, scrubs, skips and changes the speed of both. Its Replay menu picks V0 step, the V1 tween (default) or, when `v1/` is a build of `dev/session-replay-viewer-motion`, V1 with its opt-in motion models, which `motion.html` needs.

## Build a demo site

Recordings and full logs stay out of the repository. Build the site from runs that `drive/run.py` wrote and `eval/score_run.py` scored, then serve it with a server that answers HTTP range requests, which browsers need to seek video:

```bash
python3 demo/build_demo.py --runs-dir ~/runs --out ~/replay-demo --notes notes.json s02 m01 s07
npx --yes http-server@14.1.1 ~/replay-demo -p 8765 -c-1
```

The script writes `data/<run>/logs.jsonl`, links `data/<run>/recording.mp4` (copies it with `--copy`), and writes `data/runs.json` and `data/all.jsonl`. It renames `app.replay.*` events from runs recorded before the rename. `--notes` is an optional JSON file of `{"<run id>": {"label": ..., "about": ...}}`; without it, labels come from each run's arm, masking and scenario. It prints the two page paths to open.
