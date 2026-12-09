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
  - : Returns a `Timeline`: one session's `frames` (each a full wireframe list), `touches`, `resources`, declared `animations`, `scrollOffsets` by container and sequence `gaps`.
- `applyMutation(wireframes, body)`
  - : Returns a new wireframe list: removals, then additions after their `previousId`, then updates, where `null` deletes a key.
- `playbackStateAt(timeline, timeMs, { maxTweenMs?, animators? })`
  - : Returns the `PlaybackState` to draw at `timeMs`: the captured frame, or a blend toward the next, then each animator's changes.
- `tweenWireframes(from, to, progress)`, `lerpColor(a, b, progress)`
  - : The blending behind `playbackStateAt`.
- `declaredAnimator`
  - : The default animator: it adds the motion declared since the frame on screen, declared animations (`an`) and scroll offsets (`sc`, `ss`), at the playback time; see [declared motion](#declared-motion).
- `animationProgress(animation, timeMs)`, `animationValue(animation, progress)`, `animationValueAt(animation, timeMs)`, `animationEndMs(animation)`, `applyKeyPathDelta(wireframe, keyPath, before, after, anchor, layer)`, `scrollOffsetAt(offsets, timeMs)`, `cubicBezier(points, x)`, `springProgress(spring, seconds)`, `ANIMATION_KEY_PATHS`
  - : The parts of `declaredAnimator`. `springProgress` solves the damped harmonic oscillator `CASpringAnimation` models, `mass·x″ + damping·x′ + stiffness·x = 0`, exactly for underdamped, critically damped and overdamped springs.
- `toSessionFile(records, sessionId, resource?)`, `fromSessionFile(file)`
  - : Pack one session as a `SessionFile` and back. Bodies are copied as captured; resource attributes are cut to `SESSION_FILE_RESOURCE_KEYS`.
- `decodeGif(bytes)`, `decodeAnimation(bytes, makeFrame)`, `loadAnimation(asset, fetchBytes, makeFrame, storeTemplate?)`, `timelineAssets(timeline)`, `animationSources(asset, storeTemplate?)`, `animationFrameAt(animations, asset, nowMs)`
  - : Animate images the app linked with `ai` (`h` SHA-256, `u` http(s) URL, `mt` format, `st` loop start in epoch milliseconds). `decodeGif` composites each frame with transparency and disposal as browsers do, showing delays of 10 ms or less for 100 ms. `loadAnimation` tries the store (`{h}` in the template) then `u`, and returns `null` when neither decodes, so the recorded frame stays. Pass the decoded animations to `renderAt` as `animations`, keyed by `animationKey`; each draws its frame at `timeMs`, phased to `st`.
- `renderAt(ctx, timeline, timeMs, { scale?, images?, mapTiles?, tweenMs?, animators?, touches?, animations? })` (from `@otel-session-replay/core/render`)
  - : Draws exactly what `<otel-session-replay>` shows at `timeMs` (epoch milliseconds), tweens, declared animations and touch marks included, and returns the `PlaybackState` drawn. It reads no clock and no animation frame, so it is deterministic and runs headless in Node (`@napi-rs/canvas`) as in a browser (`OffscreenCanvas` or a `<canvas>`). The element draws every frame through it.
- `tilesFor(wireframe)`, `drawMap(ctx, wireframe, tiles?)`, `tileUrl(template, { z, x, y })`, `TILE_POINTS`
  - : Draw a map from its recorded camera (`mp`): the Web Mercator tiles covering the wireframe at the camera's zoom, from a `MapTileSource` whose `tile(z, x, y)` returns a loaded image or nothing yet. Without tiles, or until they load, the map is a land-coloured field with a grid that moves with the camera. `tileUrl` fills `{z}`, `{x}` and `{y}` in a template.
- `drawVideo(ctx, wireframe, background, nowMs, font)`, `videoTimeAt(playback, nowMs)`
  - : Draw a video surface (`vd`) as its background with a label of its state and playback time, which advances at the recorded rate from the anchor `at`, or from the time of the record that set it when `at` is absent.
- `tweenMapCamera(a, b, progress)`
  - : Blends two cameras: centre linearly, span geometrically, heading the short way round; `tweenWireframes` uses it.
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
    [--map-tiles <url template>] [--assets <dir or URL with {h}>]
```

`render --assets ./assets/{h}.gif`, or `OTEL_SESSION_REPLAY_ASSETS`, animates images the app linked by hash from that store; images linked by URL are fetched from it. `frames.json` lists each animated image's `origin`: `store`, `url` or `recorded`.

`list` prints each session's id, start, length and record count. `render` draws frames with `renderAt` to `frame-00000.png` and onwards, one per `1/fps` second from `--from` to `--to` (seconds after the first frame; default the whole session), or at the epoch milliseconds given by `--at`, and writes `frames.json`: for each PNG, `timeMs`, the captured frame it starts from (`frameTimeMs`, `sequence`), the tween `progress`, `screen` and the wireframe count. It needs `@napi-rs/canvas`, an optional peer dependency, and uses Inter from `/usr/share/fonts` when installed, as `Examples/SessionReplayPlayer/render.js` does. `--tween-ms 0` renders the step player's frames. `--map-tiles`, or `OTEL_SESSION_REPLAY_MAP_TILES`, is a raster tile URL template such as `https://tile.openstreetmap.org/{z}/{x}/{y}.png` for maps with a recorded camera; tiles are cached in `~/.cache/otel-session-replay/tiles`, and without it no tile is fetched. Respect the tile server's usage policy. `export` writes one session as a session file, gzipped when the name ends in `.gz`. Text and images stay masked exactly as the app captured them, since bodies are copied unchanged; resource attributes are cut to service, OS, device model and SDK, so identifiers such as `device.id` or `user.hash` don't leave.

## Description

A session file is JSON: `{ format: "otel-session-replay", version: 1, session: { id, startMs, endMs }, resource, records }`, where each record is `[offsetMs, kind, body, sequence?, screen?]` and `kind` is `s`, `m`, `r` or `c` for snapshot, mutation, resource and click. The 70-second Replay Lab fixture is 249 KB as JSON and 79 KB gzipped, from 379 KB of OTLP JSON.

Timeline order is by `sequence` where records carry it, else by time. A mutation before the first snapshot is dropped. A frame's screen is `app.screen.name` when the record has it, else the body's `scr`.

### Declared motion

Frames are presentation frames: each wireframe's `f`, `op`, `bg` and `cr` are as shown at the record's `ts`, with transforms and in-flight animations applied. Between records, `declaredAnimator` adds the motion the app declared since `ts`, so it runs at the display's refresh rate; wireframes it moves skip the blend toward the next frame, which already shows the motion. A player that ignores it still steps between frames.

Snapshot and mutation bodies may carry an `an` list of Core Animation animations, each `{id, n?, kp, b, d, from?, to?, kf?, kt?, tf?, sp?, rc?, ar?, o?}`:

| Key | Meaning |
| --- | --- |
| `id`, `n` | The layer's wireframes, `id` through `n` in paint order, its sublayers' included; `id` alone when `n` is absent |
| `kp` | Key path: `position`, `bounds.size`, `opacity`, `transform.translation`, `transform.scale`, `transform.rotation`, `backgroundColor` or `cornerRadius`; any other is ignored |
| `b` | Begin time, epoch milliseconds on the app clock, the clock of `ts` |
| `d` | Duration of one cycle in milliseconds; for a spring, its settling duration |
| `from`, `to` | Values in points: a number, a `[x, y]` or `[width, height]` pair, radians for `transform.rotation`, a number or pair for `transform.scale`, hex for `backgroundColor` |
| `kf`, `kt` | Keyframe values and their times from 0 to 1, overriding `from` and `to`; times are evenly spaced when absent |
| `tf` | Timing curve as cubic Bézier control points `[c1x, c1y, c2x, c2y]`; linear when absent |
| `sp` | `CASpringAnimation`'s `[mass, stiffness, damping, initialVelocity]`; replaces `tf` |
| `rc`, `ar` | `repeatCount` (`-1` forever, default 1) and `autoreverses` |
| `o` | The anchor `transform.scale` and `transform.rotation` turn about, `[x, y]` in screen points; the centre of `id`'s frame when absent |

At playback time `t` over the frame captured at `ts`, with `v` the animated value and both times clamped to the animation's active span, each wireframe from `id` through `n` changes by the value's change, never to the value: `position` and `transform.translation` shift `f` by `v(t) − v(ts)`; `opacity` multiplies by `v(t) / v(ts)`; `transform.scale` scales by `v(t) / v(ts)` about `o`; `transform.rotation` turns by `v(t) − v(ts)` about `o`; `bounds.size`, `backgroundColor` and `cornerRadius` add `v(t) − v(ts)`. Scale and rotation apply before the shifts, about the anchor at `ts`. A clip inside the layer's frame moves with it; any other clip stays.

Scroll offsets come in two keys. `sc`, in snapshots and in mutations when it changes, is a list of `[containerId, first, last, x, y]`: wireframes `first` through `last` sit at content offset `(x, y)`. `sc` is the full list of containers on screen, so a mutation's `sc` replaces the whole list, and `sc: []` means none remain; a single tuple is accepted too. `ss`, in mutations, is `[containerId, ms, x, y]` or a list of them, offsets sampled at display rate since the previous record. Between records, the range shifts by `(x(ts) − x(t), y(ts) − y(t))`, where the offset is interpolated linearly across the samples and every frame's `sc`, and each wireframe keeps its own clip.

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
