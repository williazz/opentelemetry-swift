# `<otel-session-replay>`

**Experimental**

The **`<otel-session-replay>`** custom element, from `@otel-session-replay/element`, plays one session of OpenTelemetry session replay logs on a canvas, tweening wireframes between captured frames at the display's refresh rate.

```html
<script type="module" src="https://cdn.jsdelivr.net/gh/williazz/opentelemetry-swift@93a84ef8/web/session-replay/embed/otel-session-replay.js"></script>
<otel-session-replay src="session.json.gz"></otel-session-replay>
```

```mermaid
flowchart LR
  A["source<br/>URL · File · records · loader"]:::outside --> B["parse<br/>session file · OTLP JSON · OTLP protobuf · gzip"]:::step
  B --> C["timeline<br/>snapshots + mutations by session.id"]:::step
  C --> D["clock<br/>play · pause · seek · speed"]:::step
  D --> E["tween + animators<br/>by wireframe id, every animation frame"]:::step
  E --> F["canvas<br/>scaled to the element"]:::outside
  D -. "timeupdate · screenchange · play · pause · ended" .-> G["your page"]:::outside
  classDef step fill:#fff2cc,stroke:#000,color:#000
  classDef outside fill:#cfe2f3,stroke:#000,color:#000
  linkStyle 5 stroke:#b45f06,color:#b45f06
```

## Attributes

- `src`
  - : The URL of a session file or an OTLP log export. Changing it reloads.
- `session-id` Optional
  - : The `session.id` to play when the source holds several. Default the earliest session.
- `autoplay` Optional
  - : Starts playing once the first page of records loads.
- `loop` Optional
  - : Starts again from the beginning on reaching the end.
- `speed` Optional
  - : The playback rate, a positive number. Default `1`.
- `hide-controls` Optional
  - : Hides the built-in controls: the centre button and the control bar. Clicks on the replay then no longer play or pause; the keyboard still does.
- `tween-ms` Optional
  - : The longest tween between two captured frames, in milliseconds. `0` steps from frame to frame. Default `450`.
- `assets` Optional
  - : Where to fetch animated images the app linked by content hash, with `{h}` for the SHA-256, such as `https://example.org/assets/{h}.gif`. Images the app linked by URL are fetched from that URL after the store. Fetches use CORS without credentials and decode into the element's own canvases, so the replay canvas stays readable; an image that can't be fetched or decoded keeps its recorded frame. `animatedImages` says which source each image used. Only GIF animates for now.
- `map-tiles` Optional
  - : A raster tile URL template, such as `https://tile.openstreetmap.org/{z}/{x}/{y}.png`, for drawing maps whose camera the app recorded. Without it no tile is fetched, so playing a replay never tells a tile server where its map looked; maps then draw as a land-coloured grid that moves with the camera. The server must allow cross-origin image loads.

## Properties

- `animatedImages` Read only
  - : For each animated image the session shows, its `key` (hash or URL) and `origin`: `store`, `url`, `recorded` or `loading`.

- `source`
  - : A `ReplaySource`: a URL string or `URL`, a `File` or `Blob`, an `ArrayBuffer` or typed array, an array of `ReplayRecord`s, a session-file object, or a `ReplayLoader`. Setting it replaces `src` and reloads.
- `src`, `sessionId`, `autoplay`, `loop`, `hideControls`, `tweenMs`
  - : Reflect the attributes above.
- `playbackRate`
  - : A number, the playback speed. Reflects `speed`.
- `currentTime`
  - : A number, seconds since the session's first frame. Setting it seeks.
- `duration` Read only
  - : A number, seconds from the first frame to the last; `NaN` before a session loads.
- `paused`, `ended` Read only
  - : Booleans, as on `HTMLMediaElement`.
- `screen` Read only
  - : A string or `null`: the screen shown now, from `app.screen.name` or else the top view controller.
- `sessions` Read only
  - : An array of `SessionSummary` (`id`, `records`, `startMs`, `endMs`), every session in the loaded records.
- `timeline` Read only
  - : The `Timeline` being played, or `null`.
- `syncedMedia` Read only
  - : The `HTMLMediaElement` passed to `syncTo()`, or `null`.
- `renderer`
  - : A `ReplayRenderer` that draws the replay in place of `renderAt`, called with the same arguments `(ctx, timeline, timeMs, options)` on a cleared canvas, for the stage and the hover preview; `null`, the default, uses `renderAt`. The element still keeps the clock, the screen name and the markers.
- `markers` Read only
  - : An array of `ReplayMarker` (`kind`, `time`, `label`), the scrubber's markers, earliest first: a `tap` per touch, a `navigation` per new screen, labelled with the screen, and an `error` per sequence gap, labelled with the records lost. `time` is seconds since the first frame.

## Methods

- `play()`
  - : Starts or resumes playback; from the start once ended. Returns a `Promise` that resolves at once. Before a session loads, it plays as soon as one does.
- `pause()`
  - : Pauses playback.
- `seek(seconds)`
  - : Moves to `seconds` since the first frame, clamped to the session.
- `load()`
  - : Reloads `source`, or `src`. Called for you when either changes.
- `syncTo(media, { startEpochMs })`
  - : Plays in step with `media`, an `HTMLMediaElement` such as the screen recording of the same session. The replay shows session time `startEpochMs + media.currentTime * 1000`, drawn at the media time of each frame a video presents, so buffering, a hidden tab or a speed change can't pull the two apart. `play()`, `pause()`, `seek()`, `playbackRate`, `paused` and `ended` then act on the media. `syncTo(null)` returns to the element's own clock.

## Events

Each event is a `CustomEvent` that doesn't bubble. All but `error` carry `detail` = `{ currentTime, duration, screen, sessionId }`.

- `loadedmetadata`
  - : The first page of records loaded and a session is ready to play.
- `progress`
  - : A later page from a `ReplayLoader` was appended.
- `timeupdate`
  - : Playback moved: about 4 times a second while playing, and after each seek.
- `screenchange`
  - : The screen shown changed.
- `play`, `pause`, `ended`
  - : Playback started, paused or reached the end.
- `error`
  - : Loading failed. `detail.error` is the `Error`.

## Description

### Sources and formats

The element sniffs what it is given. Gzip (`1f 8b`) is decompressed with `DecompressionStream`; then JSON is read as a session file when its `format` is `"otel-session-replay"`, and otherwise as OTLP JSON (one `ExportLogsServiceRequest`, an array, or JSON Lines). Anything else is read as OTLP protobuf: one `ExportLogsServiceRequest`, or the Collector file exporter's length-delimited stream. A session file is the smallest; make one with `otel-session-replay export` (see [`@otel-session-replay/core`](../core/README.md)).

It reads both generations of replay event names: `session.replay.snapshot`, `.mutation` and `.resource`, and the earlier `app.replay.*`, with their `format`, `version` and `sequence` attributes. Touches come from the bodies' `tch` samples and from `app.screen.click` and `app.widget.click` events. Records are grouped by `session.id`.

A `ReplayLoader` is an async function `({ sessionId, cursor, signal }) => ({ records | data, next })`. The element plays the first page as soon as it arrives, then calls the loader again with `next` until `next` is absent, appending each page; the duration grows as pages land.

### Playback

The SDK walks the view tree every 0.25 to 2 seconds, so captured frames are samples. Between two frames, each wireframe present in both is blended by `id`: frame, clip, opacity, corner radius, border width, and background, border and text colours. Wireframes only in the earlier frame fade out in place; ones only in the later frame fade in. Frames closer together than `tween-ms` are treated as samples of one continuous motion and interpolated across the whole gap; after a longer gap the change eases in over the last `tween-ms` before the frame that shows it, so frames still appear at their capture times.

Scored against Revyl screen recordings of five apps, the tween lowers pixel diff in motion on three of them and draws still frames as stepping does, within rounding: its largest still-frame difference, on HackerNewsDemo with default capture, is +0.01 pp of pixels (95 % CI +0.01 to +0.01), one 0.01 pp storage unit, about 40 of 397,000 pixels per frame. `tween-ms` 450 stays the default; `tween-ms="0"` steps.

After tweening, *animators* may change what is drawn. The default one adds the motion the app declared since the frame on screen, Core Animation animations (`an`, with cubic Bézier timing and springs) and scroll offsets sampled at display rate (`sc`, `ss`), so it runs at the display's refresh rate; see [declared motion](../core/README.md#declared-motion).

GPU-drawn surfaces (Metal, OpenGL, SceneKit, SpriteKit, RealityKit, video, camera, maps) arrive as placeholders labelled in `lb`, or as images when the app snapshotted them. A map with a recorded camera (`mp`) draws from `map-tiles`, its centre, span and heading tweened between frames; one without draws as plain land. A video draws its background, black by default, with its recorded state and a time that runs at the recorded rate (`vd`). Any other surface fills with its recorded background, or stays transparent when it has none, so the view behind it shows as it did before surfaces were labelled.

Drawing happens in `requestAnimationFrame` while playing and on demand while paused. Touches show as rings that grow and fade for 700 ms. The frame keeps the device's aspect ratio and fits the element's content box, at the device pixel ratio, as the element resizes. When the tab is hidden, playback pauses, and resumes when it is visible again.

### Controls

The built-in controls follow a video player's. The control bar overlays the bottom of the player: a full-width scrubber, then play and pause, back and forward 10 seconds, current and total time, the screen shown, a markers toggle, the speed menu (0.5× to 4×) and full screen. A large play and pause button sits in the centre.

While playing, the bar and centre button fade out after 2.5 seconds without pointer movement, and the pointer hides with them; moving the pointer, a key or keyboard focus on a control brings them back. While paused they stay. A click on the replay plays or pauses. On a touch screen, a tap on the replay shows or hides the controls instead, and controls grow to 48 px targets.

The scrubber shows the played part in the accent colour, how far a synced video has buffered, and the markers: taps as sky-blue dots, new screens as orange ticks and lost records as vermilion diamonds. Hovering it previews the frame at that time, drawn by `renderAt`, with the time and the screen, or the label of a marker within 6 px. The full-screen button shows only where the page may enter full screen; in an `<iframe>` that needs `allow="fullscreen"`.

### Styling

The element is a block, 600 px tall by default; set its `height` and `width` in CSS. Parts: `root`, `stage`, `canvas`, `message`, `big-play-button`, `controls`, `scrubber`, `markers`, `marker` (with `marker-tap`, `marker-navigation` or `marker-error`), `preview`, `play-button`, `skip-back-button`, `skip-forward-button`, `time`, `screen`, `markers-button`, `speed`, `speed-menu`, `fullscreen-button`. Custom properties: `--otel-replay-accent` (default Okabe–Ito blue `#0072B2`), `--otel-replay-background` (default `#141414`), `--otel-replay-device-radius`, `--otel-replay-device-border`, `--otel-replay-beside-gap` (default `16px`).

An element given `slot="beside"`, such as the session's screen recording, shows left of the replay in the stage, at the replay's height and at most half the stage's width; the replay then fits the other half. The control bar spans both, so with `syncTo()` on that video one bar plays, seeks and speeds up the recording and the replay together.

### Keyboard

With the element or one of its controls focused:

| Key | Action |
| --- | --- |
| <kbd>Space</kbd>, <kbd>K</kbd> | Play or pause; on a focused button, <kbd>Space</kbd> presses the button |
| <kbd>←</kbd>, <kbd>→</kbd> | Back or forward 10 seconds |
| <kbd>Home</kbd>, <kbd>End</kbd> | On the scrubber, the start or the end |
| <kbd>F</kbd> | Full screen |
| <kbd>M</kbd> | Show or hide the markers |
| <kbd>Esc</kbd> | Close the speed menu |

### Server rendering

Importing the package on a server is safe: the class extends a stub when `HTMLElement` is absent, and `defineOtelSessionReplay()` does nothing without `customElements`. The element draws only into its shadow root, so server HTML of a bare `<otel-session-replay>` tag hydrates without a mismatch.

## Examples

### Embed on any page

```html
<script type="module" src="https://cdn.jsdelivr.net/gh/williazz/opentelemetry-swift@93a84ef8/web/session-replay/embed/otel-session-replay.js"></script>
<otel-session-replay src="/replays/session.json.gz" autoplay loop style="height: 720px"></otel-session-replay>
```

The bundle is 48.9 kB, 17.2 kB gzipped, with no dependencies. Host the session file anywhere the page can fetch it.

### Play a dropped OTLP export

```html
<input type="file" id="file">
<otel-session-replay id="replay"></otel-session-replay>
<script type="module">
  import "@otel-session-replay/element/define";
  document.getElementById("file").onchange = (e) => {
    document.getElementById("replay").source = e.target.files[0];
  };
</script>
```

### Page a session from your backend by `session.id`

```js
const replay = document.querySelector("otel-session-replay");
replay.sessionId = "96649EF9-54DC-4FE0-B6FD-FD1172F9869F";
replay.source = async ({ sessionId, cursor, signal }) => {
  const url = new URL("/api/replay-logs", location.href);
  url.searchParams.set("session.id", sessionId);
  if (cursor) url.searchParams.set("after", cursor);
  const response = await fetch(url, { signal });
  const { otlp, next } = await response.json();
  return { data: otlp, next };
};
```

The endpoint returns OTLP JSON for one page of records and a cursor. Against Loki, query `{service_name="…"} | session_id="…"` with `direction=forward` and use the last timestamp as the cursor. Loki's OTLP ingestion keeps attributes as structured metadata, but whether it keeps the log record's event name isn't verified; map rows to `ReplayRecord`s if it doesn't.

### Play the recording beside the replay

```html
<otel-session-replay src="session.jsonl" style="height: 720px">
  <video slot="beside" src="recording.mp4" muted playsinline></video>
</otel-session-replay>
<script type="module">
  const replay = document.querySelector("otel-session-replay");
  replay.syncTo(replay.querySelector("video"), { startEpochMs: 1765000000000 });
</script>
```

### Drive it from script

```js
const replay = document.querySelector("otel-session-replay");
replay.addEventListener("screenchange", (e) => console.log(e.detail.screen, e.detail.currentTime));
await replay.play();
replay.playbackRate = 2;
replay.seek(31.2);
```

## Specifications

| Part | Source |
| --- | --- |
| Log records, event names, bodies | [OpenTelemetry Logs Data Model](https://github.com/open-telemetry/opentelemetry-specification/blob/v1.51.0/specification/logs/data-model.md) |
| OTLP JSON and protobuf | [OTLP 1.9.0](https://github.com/open-telemetry/opentelemetry-proto/blob/v1.9.0/docs/specification.md), [`logs.proto`](https://github.com/open-telemetry/opentelemetry-proto/blob/v1.9.0/opentelemetry/proto/logs/v1/logs.proto) |
| `session.id` | [Semantic conventions: session](https://github.com/open-telemetry/semantic-conventions/blob/v1.38.0/docs/registry/attributes/session.md) |
| Wireframe body, `session.replay.*` | The SessionReplay module's [README](../../../../Sources/Instrumentation/SessionReplay/README.md), format `wireframe` version 1; not standardized |
| Custom element | [HTML Standard: custom elements](https://html.spec.whatwg.org/multipage/custom-elements.html) |

## Compatibility

| Runtime | Version | Notes |
| --- | --- | --- |
| Chrome, Edge | 80+ | Tested with Playwright Chromium 159 |
| Firefox | 113+ | Gzip sources need `DecompressionStream` (113+) |
| Safari | 16.4+ | Gzip sources need `DecompressionStream` (16.4+) |
| Node.js | 20+ | Import only; the element renders in browsers |

## Related

- [Session replay viewer overview and framework wrappers](../../README.md)
- [`@otel-session-replay/core`](../core/README.md): parsing, timeline, tweening, clock, renderer and the exporter
- [SessionReplay, the iOS instrumentation](../../../../Sources/Instrumentation/SessionReplay/README.md)
