# SessionReplay

**Experimental**

**`SessionReplayInstrumentation`**, in the `SessionReplay` library of OpenTelemetry Swift, records what an iOS app shows as wireframes in OpenTelemetry log records, so a player can rebuild each session's screens from logs alone, with no screenshots or screen recording.

![Pipeline: the main thread walks windows, views and plain layers every 0.25 to 2 seconds, sooner after a touch, at a p50 of 1.31 ms per walk. A background capture queue masks text, culls hidden wireframes, diffs against the last frame and encodes JSON. The OpenTelemetry pipeline stamps resource and user attributes, batches, gzips and exports app.replay.snapshot, app.replay.mutation and app.replay.resource records over OTLP/HTTP every 5 seconds by default. A player rebuilds frames from the logs.](img/replay-pipeline.svg)

## Constructor

- [`SessionReplayInstrumentation(config:loggerProvider:sessionManager:)`](UIKit/SessionReplayInstrumentation+UIKit.swift) iOS only
  - : Creates replay of the app's UIKit and SwiftUI windows. Call it on the main actor. `config` defaults to `SessionReplayConfig.default`, `loggerProvider` to `OpenTelemetry.instance.loggerProvider`, and `sessionManager` to `SessionManagerProvider.getInstance()`.
- [`SessionReplayInstrumentation(config:source:loggerProvider:sessionManager:)`](Core/SessionReplayInstrumentation.swift)
  - : Creates replay over a custom `ReplayCaptureSource`, such as one for another UI framework or a test double. Available on every platform the package builds for, Linux included.

## Properties

- [`SessionReplayInstrumentation.config`](Core/SessionReplayInstrumentation.swift) Read only
  - : A `SessionReplayConfig`: sampling, privacy, walk interval and budget, snapshot interval and limits.
- [`SessionReplayInstrumentation.isRunning`](Core/SessionReplayInstrumentation.swift) Read only
  - : A `Bool`, `true` between `start()` and `stop()`.

[`SessionReplayConfig`](Core/SessionReplayConfig.swift) has these properties:

- `sampleRate`
  - : A `Double` in 0...1: the fraction of sessions replayed, decided once per `session.id`. Default `1`.
- `privacy`
  - : A `ReplayPrivacy` with `text` (`.all`, `.inputs` or `.none`) and `images` (`.placeholder` or `.content`). Default `.all` and `.placeholder`. Secure text entry is always masked.
- `minimumInterval`, `maximumInterval`
  - : The shortest and longest time between walks, in seconds. Default `0.25` and `2`. The interval grows by 1.5× while the screen stays unchanged and resets on a change or a touch.
- `mainThreadBudget`
  - : The largest share of main-thread time walks may take, 0...1. Default `0.02`. A slow walk stretches the interval until its cost fits.
- `fullSnapshotInterval`
  - : Seconds between full snapshots when mutations would otherwise continue. Default `60`.
- `maximumWireframes`
  - : The most wireframes one frame keeps, topmost first. Default `1500`.
- `maximumImageDimension`
  - : The longest edge of a captured image, in pixels, when `privacy.images` is `.content`. Default `96`.
- `recordsTouches`
  - : Whether touch samples ride along in records. Default `true`.

## Methods

- [`start()`](Core/SessionReplayInstrumentation.swift)
  - : Starts capturing. Call it once the app has a window. Capture pauses in the background and resumes with a full snapshot.
- [`stop()`](Core/SessionReplayInstrumentation.swift)
  - : Stops capturing. Records already emitted stay with the logger provider's processors.
- [`recordTouches(_:)`](Core/SessionReplayInstrumentation.swift)
  - : Records `ReplayTouch` samples, counts them as session activity, and brings the next walk forward. The UIKit initializer installs a recognizer that calls it.
- [`requestSnapshot()`](Core/SessionReplayInstrumentation.swift)
  - : Makes the next record a full snapshot.

## Events

Each record is an OpenTelemetry log record with an event name, emitted under the instrumentation scope `io.opentelemetry.sessionreplay`. Every record carries `session.id` from the `Sessions` module, `app.replay.format` = `"wireframe"`, `app.replay.version` = `1` and `app.replay.sequence`, a counter per process. Processors add resource and user attributes as for any other log.

- `app.replay.snapshot`
  - : A full frame. Body keys: `v` (format version), `ts` (epoch ms), `vp` (`[width, height, scale]` in points), `scr` (top view controller), `wf` (wireframes in paint order), `tch` (touches) and `st` (`[walks, cumulative walk µs]`).
- `app.replay.mutation`
  - : A diff against the previous frame: `add` (`[previousId, wireframe]` pairs), `rm` (ids) and `up` (id plus changed keys). Sent instead of a snapshot whenever it is smaller.
- `app.replay.resource`
  - : One image, only when `privacy.images` is `.content`: `id` (content hash), `mt`, `w`, `h` and `d` (base64). Each image is sent once per session; wireframes reference it by `im`.

A wireframe is `{id, k, f, cl, bg, bc, bw, cr, op, t, im, lb}`. Kind `k` is `s` (shape), `t` (text), `i` (image), `p` (placeholder for content the SDK can't see into) or `k` (keyboard). `f` and `cl` are frame and clip in screen points, colours are hex, and `t` holds the text (`v`, or its masked length `m`), colour, size, weight, alignment and line limit.

## Description

### Capture

On the main thread, the walk visits each window's `CALayer` tree through presentation layers, so animations are captured mid-flight. It reads frames, colours, corner radii and borders, and reads text from `UILabel`, `UITextField`, `UITextView` and `CATextLayer`. SwiftUI draws `Text` into bitmap layers, so for each hosting view the walk reads the display list SwiftUI last rendered, by reflection, and takes each text item's string, frame, font, colour and alignment. Text SwiftUI rasterizes under a filter, such as a sheet's vibrancy, comes from the glyph names in the RenderBox drawing's debug description. SwiftUI text is masked like any other text. Everything else runs on a serial background queue: masking, culling wireframes hidden behind opaque ones, de-duplication, diffing and JSON encoding.

### What replay can't see

- SwiftUI's display list is private. When its shape differs from what the reader expects, as it may in a future iOS, SwiftUI text falls back to sized bars labelled `lb: "drawn"`, as do SwiftUI drawings that aren't text, such as `Canvas` and chevrons. Glyph names the reader doesn't know become `?`.
- The software keyboard, `WKWebView` and other remote views render out of process. Replay draws their frames as placeholders.
- Custom `draw(_:)` content, Liquid Glass and other materials, shadows and attributed-string styling are approximated or absent.

### Privacy

By default, replay masks all text, sending only its length, and draws images as placeholders. Secure text entry is masked whatever the setting. With `.content`, images are downscaled to `maximumImageDimension` and sent once per session.

### Cost

Measured over scripted runs on a Revyl iPhone 18 Pro Max simulator, iOS 27.0, with the HackerNewsDemo Release build (p50 [95 % CI]):

| Arm | n | OTLP logs on the wire | Replay bodies, raw | App CPU | Main thread |
| --- | --- | --- | --- | --- | --- |
| Text and images shown | 10 | 72 KB/min [70–73] | 182 KB/min [171–184] | 3.0 % [2.4–3.7] | 330 ms/min [300–377] |
| Defaults (masked, placeholders) | 6 | 34 KB/min [32–36] | 119 KB/min [112–130] | 2.1 % [1.4–4.8] | 298 ms/min [287–408] |
| Replay off | 10 | 452 B/min [444–455] | none | 1.9 % [1.5–3.1] | none |

A walk takes a p50 of 2.12 ms [1.91–2.66], and walking uses 0.55 % of main-thread time. Reading SwiftUI display lists added 0.81 ms per walk [0.60–1.08] over the 1.31 ms before it. Most of that is reflection metadata SwiftUI's private types build once per process, 35–64 ms each the first time a type is read; after that, reads cost about 0.27 ms per walk in a pilot run with timing counters. The 83-second scripted runs amortize it poorly. The Revyl H.264 recording of the same runs is 20.0 MB/min [19.6–20.4]. The [eval](../../../Examples/SessionReplayPlayer/eval/README.md) scores replay fidelity against that recording, frame by frame.

## Examples

### Record a UIKit or SwiftUI app

```swift
import SessionReplay

@MainActor
func startReplay() -> SessionReplayInstrumentation {
  let replay = SessionReplayInstrumentation(config: SessionReplayConfig(sampleRate: 0.1))
  replay.start()
  return replay
}
```

Call it after registering a logger provider with an exporter and once a window exists; records flow through that provider. Keep the returned instance alive. The [HackerNewsDemo](../../../Examples/HackerNewsDemo/HackerNewsDemo/Telemetry.swift) app shows a full setup.

### Show text and images while testing

```swift
let replay = SessionReplayInstrumentation(
  config: SessionReplayConfig(privacy: ReplayPrivacy(text: .none, images: .content))
)
```

### Play a session back

```bash
cd Examples/SessionReplayPlayer && npm ci
node render.js logs.jsonl frames/ --every 500
```

`render.js` reads OTLP JSON export requests, one per line, and writes one PNG every 500 ms of session time. `index.html` plays the same file in a browser.

## Specifications

| Part | Source |
| --- | --- |
| Log record, event name, body | [OpenTelemetry Logs Data Model](https://github.com/open-telemetry/opentelemetry-specification/blob/v1.51.0/specification/logs/data-model.md) |
| `session.id` | [Semantic conventions: session](https://github.com/open-telemetry/semantic-conventions/blob/v1.38.0/docs/registry/attributes/session.md) |
| `app.replay.*` names | Not standardized. `app.*` belongs to the client-side semantic conventions; see [Design chosen](docs/research.md#design-chosen-for-sessionreplay). |
| Wireframe body | This module, format version `1`, modelled on rrweb and PostHog mobile wireframes ([research](docs/research.md)) |

## Compatibility

| Platform | UIKit capture | Pipeline (`source:` initializer) |
| --- | --- | --- |
| iOS 15+ | Yes | Yes |
| macOS, tvOS, watchOS, visionOS | No | Yes |
| Linux | No | Yes |

SwiftUI text was verified on iOS 27 and follows the renderer paths Datadog uses back to iOS 17. On other versions it may fall back to bars.

## Related

- [Research: iOS session replay without screen recording](docs/research.md)
- [Eval thesis](docs/eval/thesis.md) and [harness](../../../Examples/SessionReplayPlayer/eval/README.md)
- [`Sessions`](../Sessions/README.md)
- [Session replay player](../../../Examples/SessionReplayPlayer/)
