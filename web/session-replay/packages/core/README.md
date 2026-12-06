# `@otel-session-replay/core`

**Experimental**

**`@otel-session-replay/core`** reads OpenTelemetry session replay logs, rebuilds each session's frames, tweens between them, keeps playback time, and draws frames on a 2D canvas, with no runtime dependencies. It also ships **`otel-session-replay`**, a command that exports one session as a static file.

```mermaid
flowchart LR
  A["OTLP logs<br/>JSON · JSONL · protobuf · gzip"]:::outside --> B["parseOtlpJson<br/>parseOtlpProtobuf"]:::step
  B --> C["toReplayRecords<br/>session.replay.* · app.replay.*"]:::step
  C --> D["buildTimeline<br/>by session.id"]:::step
  D --> E["playbackStateAt<br/>tween + animators"]:::step
  E --> F["renderState<br/>canvas 2D"]:::outside
  C --> G["toSessionFile<br/>otel-session-replay export"]:::step
  G --> H["session.json.gz"]:::outside
  classDef step fill:#fff2cc,stroke:#000,color:#000
  classDef outside fill:#cfe2f3,stroke:#000,color:#000
```

## Functions

- `parseOtlpJson(text)`
  - : Returns `OtlpLogRecord[]` from one `ExportLogsServiceRequest` in JSON, an array of them, or JSON Lines.
- `parseOtlpProtobuf(bytes, { delimited? })`
  - : Returns `OtlpLogRecord[]` from a binary request, or with `delimited`, a stream of requests each prefixed by a 4-byte big-endian length.
- `toReplayRecords(logs)`
  - : Returns `ReplayRecord[]`: the snapshot, mutation, resource and click records among `logs`, from either event-name generation, skipping records without `session.id` or of another body version.
- `parseReplayData(data)`
  - : Returns a `Promise` of `ReplayRecord[]` from a string, bytes or `Blob` in any supported format, gzipped or not.
- `readReplaySource(source, onPage, { sessionId?, signal? })`
  - : Reads any `ReplaySource`, calling `onPage` with each page of records; a `ReplayLoader` is called until it returns no `next` cursor.
- `listSessions(records)`
  - : Returns `SessionSummary[]`, earliest first.
- `buildTimeline(records, sessionId?)`
  - : Returns a `Timeline`: one session's `frames` (each a full wireframe list), `touches`, `resources`, declared `animations` and sequence `gaps`.
- `applyMutation(wireframes, body)`
  - : Returns a new wireframe list: removals, then additions after their `previousId`, then updates, where `null` deletes a key.
- `playbackStateAt(timeline, timeMs, { maxTweenMs?, animators? })`
  - : Returns the `PlaybackState` to draw at `timeMs`: the captured frame, or a blend toward the next, then each animator's changes.
- `tweenWireframes(from, to, progress)`, `lerpColor(a, b, progress)`
  - : The blending behind `playbackStateAt`.
- `declaredAnimator`, `animationProgress`, `animationValue`, `applyKeyPath`, `cubicBezier`
  - : The default animator for declared Core Animation-style animations, and its parts.
- `toSessionFile(records, sessionId, resource?)`, `fromSessionFile(file)`
  - : Pack one session as a `SessionFile` and back. Bodies are copied as captured; resource attributes are cut to `SESSION_FILE_RESOURCE_KEYS`.
- `renderAt(ctx, timeline, timeMs, { scale?, images?, tweenMs?, animators?, touches? })` (from `@otel-session-replay/core/render`)
  - : Draws exactly what `<otel-session-replay>` shows at `timeMs` (epoch milliseconds), tweens, declared animations and touch marks included, and returns the `PlaybackState` drawn. It reads no clock and no animation frame, so it is deterministic and runs headless in Node (`@napi-rs/canvas`) as in a browser (`OffscreenCanvas` or a `<canvas>`). The element draws every frame through it.
- `renderState(ctx, state, options)`, `drawWireframe`, `drawTouches` (from `@otel-session-replay/core/render`)
  - : The drawing behind `renderAt`, on any `CanvasRenderingContext2D`-like context.

## Classes

- `PlaybackClock`
  - : A media clock over session time with `play()`, `pause()`, `seek(timeMs)`, `playbackRate`, `loop`, `playing` and `ended`. It holds no timers; `time()` computes the position from an injectable `now`.

## Command

```
otel-session-replay list <logs>...
otel-session-replay export <logs>... [--session <session.id>] [--output session.json.gz]
otel-session-replay render <logs or session file>... --output <dir> [--fps 30 | --at <epoch ms>,...]
    [--from <s>] [--to <s>] [--session <session.id>] [--scale 1] [--tween-ms 450] [--no-touches]
```

`list` prints each session's id, start, length and record count. `render` draws frames with `renderAt` to `frame-00000.png` and onwards, one per `1/fps` second from `--from` to `--to` (seconds after the first frame; default the whole session), or at the epoch milliseconds given by `--at`, and writes `frames.json`: for each PNG, `timeMs`, the captured frame it starts from (`frameTimeMs`, `sequence`), the tween `progress`, `screen` and the wireframe count. It needs `@napi-rs/canvas`, an optional peer dependency, and uses Inter from `/usr/share/fonts` when installed, as `Examples/SessionReplayPlayer/render.js` does. `--tween-ms 0` renders the step player's frames. `export` writes one session as a session file, gzipped when the name ends in `.gz`. Text and images stay masked exactly as the app captured them, since bodies are copied unchanged; resource attributes are cut to service, OS, device model and SDK, so identifiers such as `device.id` or `user.hash` don't leave.

## Description

A session file is JSON: `{ format: "otel-session-replay", version: 1, session: { id, startMs, endMs }, resource, records }`, where each record is `[offsetMs, kind, body, sequence?, screen?]` and `kind` is `s`, `m`, `r` or `c` for snapshot, mutation, resource and click. The 70-second Replay Lab fixture is 249 KB as JSON and 79 KB gzipped, from 379 KB of OTLP JSON.

Timeline order is by `sequence` where records carry it, else by time. A mutation before the first snapshot is dropped. A frame's screen is `app.screen.name` when the record has it, else the body's `scr`.

## Examples

### Export a session for a web page

```bash
cd web/session-replay && pnpm install && pnpm build
node packages/core/bin/otel-session-replay.mjs list logs.jsonl
node packages/core/bin/otel-session-replay.mjs export logs.jsonl --session 96649EF9-54DC-4FE0-B6FD-FD1172F9869F -o session.json.gz
```

```
96649EF9-54DC-4FE0-B6FD-FD1172F9869F	2026-12-06T08:42:06.905Z	70.6 s	155 records
wrote session.json.gz: session 96649EF9-54DC-4FE0-B6FD-FD1172F9869F, 79244 bytes
```

### Render a time range at 30 fps

```bash
node packages/core/bin/otel-session-replay.mjs render fixtures/replay-lab.session.json.gz -o frames/ --from 38 --to 39 --fps 30 --scale 2
```

```
31 frames from session 452BE7CF-DE12-490A-BB0B-0C9CAB20A9BE to frames/
```

### Render a frame in Node

```js
import { readFileSync, writeFileSync } from "node:fs";
import { createCanvas } from "@napi-rs/canvas";
import { buildTimeline, parseReplayData } from "@otel-session-replay/core";
import { renderAt } from "@otel-session-replay/core/render";

const timeline = buildTimeline(await parseReplayData(readFileSync("session.json.gz")));
const { width, height } = timeline.frames[0].viewport;
const canvas = createCanvas(width * 2, height * 2);
renderAt(canvas.getContext("2d"), timeline, timeline.startMs + 31_200, { scale: 2 });
writeFileSync("frame.png", canvas.toBuffer("image/png"));
```

## Specifications

See [`<otel-session-replay>`](../element/README.md#specifications).

## Compatibility

| Runtime | Version |
| --- | --- |
| Browsers | ES2022 with `BigInt`; gzip needs `DecompressionStream` |
| Node.js | 20+ (tested on 24) |

## Related

- [`<otel-session-replay>`](../element/README.md)
- [Session replay viewer overview](../../README.md)
