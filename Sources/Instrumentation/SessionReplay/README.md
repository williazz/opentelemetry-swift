# SessionReplay

**Experimental**

**`SessionReplayInstrumentation`**, in the `SessionReplay` library of OpenTelemetry Swift, records what an iOS app shows as wireframes in OpenTelemetry log records, so a player can rebuild each session's screens from logs alone, with no screenshots or screen recording.

![Pipeline: the main thread walks windows, views and plain layers every 0.25 to 2 seconds, sooner after a touch, at a p50 of 2.12 ms per walk. A background capture queue masks text, culls hidden wireframes, diffs against the last frame and encodes JSON. The OpenTelemetry pipeline stamps resource and user attributes, batches, gzips and exports session.replay.snapshot, session.replay.mutation and session.replay.resource records over OTLP/HTTP every 5 seconds by default. A player rebuilds frames from the logs.](img/replay-pipeline.svg)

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
  - : A `ReplayPrivacy` with `text` (`.all`, `.inputs` or `.none`), `images` (`.placeholder` or `.content`), `maps` (`.placeholder` or `.camera`) and `video` (`.state` or `.source`). Default `.all`, `.placeholder`, `.placeholder` and `.state`. Secure text entry is always masked. See [Privacy](#privacy) and [GPU surfaces](#gpu-surfaces).
- `minimumInterval`, `maximumInterval`
  - : The shortest and longest time between walks, in seconds. Default `0.25` and `0.8`. The interval grows by 1.5× while the screen stays unchanged and resets on a change or a touch. A change no touch announces, such as content arriving from the network, waits at most `maximumInterval` for a walk.
- `mainThreadBudget`
  - : The largest share of main-thread time walks may take, 0...1. Default `0.02`. Walks may spend up to 100 ms of main-thread time saved while idle, so one slow walk doesn't pause replay; once that is spent, the interval stretches until the cost fits, up to `maximumInterval`.
- `fullSnapshotInterval`
  - : Seconds between full snapshots when mutations would otherwise continue. Default `60`.
- `maximumWireframes`
  - : The most wireframes one frame keeps, topmost first. Default `1500`.
- `maximumImageDimension`
  - : The longest edge of a captured image, in pixels, when `privacy.images` is `.content`. Default `96`.
- `walksOnChange`, `capturesAnimations`, `samplesScrolling` (deprecated)
  - : No effect. They're kept so existing call sites compile. The motion capture they switched on was removed after it failed eval `wmd`; see [Capture](#capture).
- `recordsTouches`
  - : Whether touch samples ride along in records and completed taps become `app.screen.click` or `app.widget.click` events. Default `false`. See [Privacy](#privacy).
- `capturesWebViews` (deprecated)
  - : No effect; web views are always captured. It's kept so existing call sites compile, and setting it to `false` changes nothing. To keep a page's content out of replay, use the [privacy settings](#privacy) or `.hide` on the web view. See [Web views](#web-views).
- `webViewBytesPerMinute`
  - : The most bytes of page events each web view sends per minute, at least `10000`. Default `2_000_000`. See [Web views](#web-views).

## Methods

- [`start()`](Core/SessionReplayInstrumentation.swift)
  - : Starts capturing. Call it once the app has a window. Capture pauses in the background and resumes with a full snapshot.
- [`stop()`](Core/SessionReplayInstrumentation.swift)
  - : Stops capturing. Records already emitted stay with the logger provider's processors.
- [`recordTouches(_:)`](Core/SessionReplayInstrumentation.swift)
  - : Records `ReplayTouch` samples, counts them as session activity, and brings the next walk forward. The UIKit initializer installs a recognizer that calls it.
- [`requestSnapshot()`](Core/SessionReplayInstrumentation.swift)
  - : Makes the next record a full snapshot.
- [`UIView.sessionReplayPrivacy`](UIKit/ReplayPrivacy+UIKit.swift)
  - : A `ReplayPrivacyOverride` (`.mask`, `.unmask` or `.hide`) for a view and its subtree, or `nil` to inherit. iOS only.
- [`View.sessionReplayPrivacy(_:)`](UIKit/ReplayPrivacyView.swift)
  - : The same for a SwiftUI view. It hosts the content in a nested `UIHostingController` whose view carries the override, and forwards the environment. iOS 16 and later.

## Events

Each record is an OpenTelemetry log record with an event name, emitted under the instrumentation scope `io.opentelemetry.sessionreplay`. Every record carries `session.id` from the `Sessions` module, `session.replay.format`, `session.replay.version` = `1` and `session.replay.sequence`. The format is `"wireframe"` for snapshots, mutations and resources and `"rrweb"` for web records. The sequence counts per format, per process: wireframe records and resources share one counter and web records have their own, so a viewer that reads only wireframes sees no gaps. Snapshots and mutations also carry `app.screen.name` when the `Screen` instrumentation is installed: replay listens for its screen-change notification by name, without depending on the module, and stamps the screen that was current when the frame was walked. `app.screen.id` is never set, because the `Screen` instrumentation doesn't announce one. Processors add resource and user attributes as for any other log.

- `session.replay.snapshot`
  - : A full frame. Body keys: `v` (format version), `ts` (epoch ms), `vp` (`[width, height, scale]` in points), `scr` (top view controller), `wf` (wireframes in paint order), `tch` (touch samples, `[epoch ms, phase, x, y]` with phase 0 down, 1 move, 2 up, for drawing gestures) `an`, `sc` and `ss` (see below) and `st` (`[walks, cumulative walk µs, longest walk µs since the previous record]`).
- `session.replay.mutation`
  - : A diff against the previous frame: `add` (`[previousId, wireframe]` pairs), `rm` (ids) and `up` (id plus changed keys), plus animations not sent before (`an`), the whole `sc` list when an offset changed, and new scroll samples (`ss`). Sent instead of a snapshot whenever it is smaller.
- `session.replay.resource`
  - : One image, only when `privacy.images` is `.content`: `id` (content hash), `mt`, `w`, `h` and `d` (base64). Each image is sent once per session; wireframes reference it by `im`.
- `session.replay.web`
  - : Page events from one web view: `v` (format version), `ts` (epoch ms of the first event), `wv` (the id of the web view's placeholder wireframe), `in` (`[top, left, bottom, right]` content insets in points) and `ev`, a JSON string holding an array of [rrweb](https://github.com/rrweb-io/rrweb/blob/f992c038f96f9321c03ba6ae1b256a8a6cd238ee/packages/types/src/index.ts) 2.4.0 events. A batch over 128 KB is split into chunks that carry `ck` (`[index, count]`) and `ep`, a piece of the same string; joining the pieces in index order gives `ev`. `dr` (`[batches, bytes]`) reports what the SDK dropped for this view since its last record. No `app.screen.name`.
- `app.screen.click`
  - : A completed tap, a touch that ends within 10 points of where it began, with no body. Attributes: `session.id`, `app.screen.coordinate.x` and `app.screen.coordinate.y` in absolute screen pixels, and `app.screen.name` when known. Emitted only while touches are recorded and the session is replayed.
- `app.widget.click`
  - : The same, instead of `app.screen.click`, when the tapped view, or the `UIControl` that contains it, has an `accessibilityIdentifier`, which becomes `app.widget.id`. `app.widget.name` is not set, because it would carry the view's visible text past masking.

A wireframe is `{id, k, f, cl, bg, bc, bw, cr, op, t, im, lb, mp, vd}`. Kind `k` is `s` (shape), `t` (text), `i` (image), `p` (placeholder for content the SDK can't see into) or `k` (keyboard). `f` and `cl` are frame and clip in screen points, colours are hex, and `t` holds the text (`v`, or its masked length `m`), colour, size, weight, alignment and line limit. A placeholder's `lb` says what it stands for: `web`, `remote`, `hidden`, or a GPU surface, `map`, `video`, `metal`, `opengl`, `sprite`, `scene`, `reality` or `camera`; its `bg` is the colour its renderer clears to when the SDK can read it (a SpriteKit scene's background, a SceneKit scene's colour background, an `MTKView`'s changed `clearColor`), else the surface's own background, which shows around a letterboxed picture.

- `mp`, on a `map`: `{c: [latitude, longitude], span: [latitude delta, longitude delta], hd, pt, ty, dk}`. `ty` is always sent, one of `standard`, `satellite`, `hybrid` or `muted`, with `dk` for dark appearance. The camera, `c` and `span` with heading `hd` and pitch `pt` in degrees, is sent only with `maps` set to `.camera`; without `c` a viewer draws a plain map of that type.
- `vd`, on a `video`: the playback, `{st, t, at, d, r, vr, u}`. `st` is `play`, `pause` or `wait`; `t` is the media time in ms at epoch ms `at`, so a viewer shows `t + r × (now − at)`; `d` is the length in ms; `vr` is the picture's rectangle in screen points; `u` is the media's address. While the video plays on schedule, `t` and `at` are not resent.

An animation in `an` is `{id, n, kp, b, d, from, to, kf, kt, tf, sp, rc, ar, o}`. It moves wireframes `id` through `n` in paint order. `kp` is `position`, `translation`, `scale`, `opacity`, `bounds.size`, `backgroundColor` or `cornerRadius`; `b` is its begin in epoch ms and `d` its duration in ms. Values come as `from` and `to`, or keyframes `kf` at times `kt`, eased by a cubic Bézier `tf` or a spring `sp` (`[mass, stiffness, damping, velocity]`). `rc` is the repeat count, `-1` for forever, `ar` marks autoreverse and `o` is the point `scale` scales about. The frame `f` of each wireframe is where the walk saw it at `ts`, so a viewer applies the change since `ts`: position and translation add `value(t) − value(ts)`, opacity and scale multiply by `value(t) / value(ts)`, and size, colour and radius change only the animated layer's own wireframes. Clips inside the animated layer move with it.

`sc` lists each scroll container's offset as `[containerId, first, last, x, y]`, where `first` through `last` are the wireframes it scrolls. `ss` holds samples `[containerId, epoch ms, x, y]` taken between walks; a viewer interpolates them and shifts the container's wireframes by the difference from the offset in `sc`.

The UIKit capture source sends no `an`, `sc` or `ss`; a custom `ReplayCaptureSource` may, through `CapturedGroup` and `ReplayCapture.scrollSamples`.

## Description

### Capture

On the main thread, the walk visits each window's `CALayer` tree through presentation layers, so animations are captured mid-flight. It reads frames, colours, corner radii and borders, and reads text from `UILabel`, `UITextField`, `UITextView` and `CATextLayer`. SwiftUI draws `Text` into bitmap layers, so for each hosting view the walk reads the display list SwiftUI last rendered, by reflection, and takes each text item's string, frame, font, colour and alignment. Text SwiftUI rasterizes under a filter, such as a sheet's vibrancy, comes from the glyph names in the RenderBox drawing's debug description. SwiftUI text is masked like any other text. Everything else runs on a serial background queue: masking, culling wireframes hidden behind opaque ones, de-duplication, diffing and JSON encoding.

The walk doesn't request walks on layer changes, declare Core Animation animations, or sample scroll offsets between walks. Two preregistered experiments tested all three and kept none: a 190-run study on five apps ([thesis-gap.md](docs/eval/thesis-gap.md)), and a 42-run round on Wikipedia ([thesis-motion-default.md](docs/eval/thesis-motion-default.md)). In that round, the replay came no closer to the recording, on motion or on changes the app made without a touch. The app's main thread also did about 6 % more work per minute.

### Web views

The walk attaches every `WKWebView` it meets, by class, so web views the app doesn't own count too. It adds a user script to the view's `configuration.userContentController` that starts rrweb's recorder at document start in every frame, plus a script message handler, and runs the script in the page already loaded. The page batches events for up to a second and posts them; the SDK stamps them with the placeholder's id and content insets and emits them through the same pipeline. A viewer draws the page over the placeholder, at its frame, clip and opacity. The page restores itself from a full snapshot after the app returns to the foreground, after a back-forward cache restore, and every `fullSnapshotInterval`. After each full snapshot and on resize, it sends its `env(safe-area-inset-*)` values as an `otel.safe-area` rrweb custom event, which a viewer needs to lay out a page padded by the safe area.

| Surface | Replay |
| --- | --- |
| `WKWebView` in a native app | The page |
| Capacitor, Ionic and Cordova apps, whose UI is one `WKWebView` | The page |
| `react-native-webview`, whose native view hosts a `WKWebView` | The page |
| `webview_flutter`, a platform view hosting a `WKWebView` | The page |
| In-app browsers built on `WKWebView`, such as Firefox | The page |
| `SFSafariViewController` | A placeholder labelled `safari`, with the host of the URL it opened as display text |
| `ASWebAuthenticationSession` | A placeholder labelled `sign-in`, with the host of its URL as display text |

`SFSafariViewController` and the sign-in sheet render in another process and take no script. Neither exposes its URL, so the SDK wraps their initializers to keep the host, which `.all` text masking masks.

**Byte cap.** Each web view has a bucket of `webViewBytesPerMinute` bytes that refills continuously. A batch is sent while the bucket holds any bytes and may overdraw it, so a large full snapshot always gets through. Once the bucket is overdrawn, batches are dropped until the refill repays it; then the page sends an `otel.replay.dropped` custom event with the events and bytes lost and a full snapshot, so the replay resumes whole. The SDK enforces a second bucket of twice the cap on what pages post. Pages measured in the eval sent up to 1.5 MB per minute raw (a Reddit client loading 210 comments); a 1 MB cap froze its replay for 40 s.

**Limits:**

- Unmasked pages can reference external assets by URL. Assets that require the app's cookies may not replay. Masked pages never export an asset's original address; see [Privacy](#privacy).
- Canvas content, video frames and pinch zoom aren't recorded.
- On masked pages, a cross-origin frame sanitizes events before sending them to the parent. The isolated recorders use [authenticated encryption](WebKit/script/PATCHES.md#private-frame-sender-private-frame-receiver-and-private-frame-options) between frames. A frame without a secure context or Web Crypto cannot use this relay. Reattaching to the same document with a new recording generation also disables the relay until navigation. The isolated recorder observes DOM changes but does not intercept the page world's JavaScript animation or CSSOM methods. On unmasked pages, a cross-origin frame loaded before attachment is recorded only after it navigates.

### What replay can't see

- SwiftUI's display list is private. When its shape differs from what the reader expects, as it may in a future iOS, SwiftUI text falls back to sized bars labelled `lb: "drawn"`, as do SwiftUI drawings that aren't text, such as `Canvas` and chevrons. Glyph names the reader doesn't know become `?`.
- The software keyboard, `SFSafariViewController` and other remote views render out of process. Replay draws their frames as placeholders.
- GPU surfaces have no view tree. See [GPU surfaces](#gpu-surfaces).
- Custom `draw(_:)` content, Liquid Glass and other materials, shadows and attributed-string styling are approximated or absent.

### GPU surfaces

Maps, video, Metal, OpenGL ES, SpriteKit, SceneKit and RealityKit views draw pixels the view tree doesn't describe. The walk finds them by class name, so apps that don't link MapKit, AVFoundation, SpriteKit or SceneKit don't load them, and draws each as a placeholder labelled with what it is, filled with the colour its renderer clears to when the SDK can read it, else the surface's background or its nearest enclosing view's, over which their UIKit controls draw as usual. A map's placeholder also sends its type in `mp` (`ty`, and `dk` in dark mode), so a viewer can fill it with imagery's tone for satellite and hybrid maps and with land otherwise. Two settings send more:

- **Maps** (`privacy.maps = .camera`). An `MKMapView`, which SwiftUI's `Map` hosts, adds its camera to `mp`; its own tile layers and backdrop are skipped, and its annotation views draw as usual. A viewer draws a map of the same place from any raster tile server.
- **Video** (`privacy.video`). An `AVPlayerLayer`, alone or in `AVPlayerViewController` or SwiftUI's `VideoPlayer`, sends its playback in `vd`, read by Key-Value Coding. `.source` adds the media's scheme, host and path, only for `http` and `https`; never a query, user or fragment, which may hold a token, and never a file path.
Libraries that draw their own video into a Metal or OpenGL ES layer, such as libVLC, are Metal or OpenGL ES surfaces: their playback state isn't read.

### Privacy

Masking happens on the device, on the capture queue, before a record is emitted. A masked string leaves only its length; an image left as a placeholder leaves only its frame.

**Defaults.** All text is masked, images are placeholders, and touches are not recorded. Touches are off because exact tap positions on a custom PIN pad or keypad give its code away, and replay can't tell such a pad from other buttons. Datadog makes the same call with `touchPrivacyLevel: TouchPrivacyLevel = .hide` ([`SessionReplayConfiguration.swift`][dd-touch]).

**Guarantees, whatever `privacy` says:**

- Secure text is masked at a fixed length of 3, so it doesn't reveal its length. Secure means `isSecureTextEntry`, or a `textContentType` of `.password`, `.newPassword`, `.oneTimeCode`, `.creditCardNumber` or, on iOS 17 and later, any other credit-card type. SwiftUI `SecureField` is secure, and a `TextField` with one of these content types is too.
- Everything inside an input, such as its placeholder label, takes the input's role, so `.inputs` masks it and a secure field masks it at fixed length.
- `.mask` masks all text and images in a subtree. `.hide` draws the subtree as one placeholder labelled `hidden`, captures nothing inside it and drops touches on it. `.unmask` shows the subtree's text and, when `privacy.images` is `.content`, its images, but never secure text.
- In web views, password fields and fields whose `autocomplete` is `one-time-code`, `current-password`, `new-password`, `cc-number`, `cc-csc` or `cc-exp` are always masked at a fixed length of 3, as native secure text is.
- With `recordsTouches` on, touches are dropped while a secure field edits. The system keyboard renders out of process, so its key taps never reach the app's recognizer: in the privacy eval, three key taps typed `qwe` into the email field and replay recorded no touch sample or click for them, and a tap beside a one-time-code field while it edited was dropped ([privacy check](../../../Examples/SessionReplayPlayer/eval/README.md#privacy-check)).

**Web views.** With the default `.all` text setting or a `.mask` override, the SDK sanitizes page events on the device, before export. The viewer receives the existing rrweb format; it does not need a new privacy filter.

| Page field | What the masked recording contains |
| --- | --- |
| Page address, navigation link or form target | The page and supported same-origin targets keep their scheme, host and port. Each decoded UTF-16 unit in a path segment becomes `*`. Slashes remain. No user information, query or fragment. For example, `/one/two?q=x` becomes `/***/***`. Off-origin, unsupported and nonhierarchical destinations are omitted or empty. The SDK drops URL attributes on unrelated elements, such as `action` on a `div`. |
| Text, labels and form values | Mask characters, not values. Recognized sensitive inputs use the fixed mask described above. Unrecognized attributes and metadata are omitted. |
| DOM identifiers | Opaque names local to the page. Supported selectors, ID references and local SVG fragments use the same names. Simple `data-*` selectors can match opaque attribute names and values; structured payloads such as `data-mw` and `data-parsoid` are omitted. |
| CSS, including inline and changed styles | Supported rules keep their rendering values and known font fallbacks. Custom properties and `var()` references share opaque names. Some attribute selectors use opaque match markers instead of the tested attributes. Free-form text, imports and unsupported syntax are omitted. Inaccessible external sheets are omitted rather than fetched by their original address. Masked layout can differ from the page. |
| Assets | Readable style sheets are sanitized and inlined. Supported same-origin fonts and **explicitly enabled** images can reference a preconfigured content-addressed store through an opaque URL and an `otel.asset` digest. The SDK emits neither the source path nor the asset bytes in the web event. A missing store entry falls back to the browser's font or an unavailable image; replay does not retry the original URL. With the default image policy or a `.mask` override, image URLs and image digests are not sent. |

Replay never follows links. A destination on another origin could reveal what the page links to, so the SDK compares scheme, hostname and port against the page, not the document's `<base>` element. There is no path exemption based on `.css`, a font extension or a custom scheme: a resource name can contain user content just as a navigation target can. The page origin, retained path segment lengths, DOM structure, styling and relationships between repeated opaque names remain observable. A resource digest can identify a known asset; only populate the replay asset store with resources intended for viewers.

`.inputs` still masks inputs, including hidden fields. `.none` and `.unmask` use the original page serialization rather than the default metadata filter. `.unmask` keeps inputs masked and only shows images when `privacy.images` is `.content`; `.hide` excludes the page.

**[Privacy gate exception](docs/eval/thesis-web-field-privacy.md#merge-exception-december-18-2026).** The default metadata fix was approved without a passing four-app privacy scan. Firefox introduced no new word and field-kind pairs. The comparator counted a shared CSS grid-sizing keyword as content because it did not parse the `grid-template` shorthand. Kiwix, Wikipedia and NetNewsWire had not run on this build at approval.

**Limits:**

- Non-secure masked text keeps its length, which can identify short values.
- Text that shows a secret outside an input, such as a label echoing a code, is display text. Mask it with `.mask` or `.hide`.
- A custom PIN pad built from buttons is not an input. With touches on, its taps are recorded unless the pad is hidden with `.hide`.
- Email addresses, phone numbers and postal addresses are not secure. Default masking covers them; `.inputs` and `.none` send them as typed. Datadog treats them as sensitive ([`UIView+SessionReplay.swift`][dd-sensitive]).
- Screen names, view-controller class names and accessibility identifiers are sent as they are.
- With `.content`, images are downscaled to `maximumImageDimension` and sent once per session, unmasked.
- A map's camera says where the user is looking, which may be where they are; a video's address may name what they watch. Both are opt-in and dropped wherever text is masked: under `.mask` or `.hide`, and everywhere while `text` is `.all`, unless a view sets `.unmask`. Video playback state follows the same rule.

### Cost

Measured over scripted runs on a Revyl iPhone 18 Pro Max simulator, iOS 27.0, with the HackerNewsDemo Release build and touches recorded, which the eval needs for alignment (p50 [95 % CI]):

| Arm | n | OTLP logs on the wire | Replay bodies, raw | App CPU | Main thread |
| --- | --- | --- | --- | --- | --- |
| Text and images shown | 10 | 72 KB/min [70–73] | 182 KB/min [171–184] | 3.0 % [2.4–3.7] | 330 ms/min [300–377] |
| Defaults (masked, placeholders) | 6 | 34 KB/min [32–36] | 119 KB/min [112–130] | 2.1 % [1.4–4.8] | 298 ms/min [287–408] |
| Replay off | 10 | 452 B/min [444–455] | none | 1.9 % [1.5–3.1] | none |

With web view capture on, the HackerNewsDemo web lab, a page with a ticking banner, a list and a form, sent 35.8 KB/min of OTLP logs against 24.5 KB/min off: +11.4 KB/min [10.9–12.0], from about 86 KB/min of raw page events. App CPU did not change (+0.0 points [−0.9–0.7]), nor did main-thread time (−37 ms/min [−88–14]); n = 10 per arm, text and images shown.

A walk takes a p50 of 2.12 ms [1.91–2.66], and walking uses 0.55 % of main-thread time. Reading SwiftUI display lists added 0.81 ms per walk [0.60–1.08] over the 1.31 ms before it. Most of that is reflection metadata SwiftUI's private types build once per process, 35–64 ms each the first time a type is read; after that, reads cost about 0.27 ms per walk in a pilot run with timing counters. The 83-second scripted runs amortize it poorly. A walk reads SwiftUI text for at most 6 ms and resumes the rest on the next walk, so text deferred this way appears one walk later. With that cap, the slowest single walk in a Wikipedia run fell from a p50 of 101 ms to 32 ms (n = 10 per arm). It still exceeds a 16.7 ms frame, because the first reflection of a SwiftUI type, 10 to 16 ms, cannot be split. The Revyl H.264 recording of the same runs is 20.0 MB/min [19.6–20.4]. The [eval](../../../Examples/SessionReplayPlayer/eval/README.md) scores replay fidelity against that recording, frame by frame.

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

### Mask, unmask or hide one view

```swift
balanceLabel.sessionReplayPrivacy = .mask
cardView.sessionReplayPrivacy = .hide

Text(account.number).sessionReplayPrivacy(.hide)
```

### Keep a web view out of replay

Web views are always recorded, under the same privacy settings as native views. To send nothing from one, hide it: replay draws its placeholder and attaches no recorder.

```swift
checkoutWebView.sessionReplayPrivacy = .hide
```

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

`render.js` reads OTLP JSON export requests, one per line, and writes one PNG every 500 ms of session time. `index.html` plays the same file in a browser, and `compare.html` plays it beside the session's screen recording. See the [player README](../../../Examples/SessionReplayPlayer/README.md).

## Specifications

| Part | Source |
| --- | --- |
| Log record, event name, body | [OpenTelemetry Logs Data Model](https://github.com/open-telemetry/opentelemetry-specification/blob/v1.51.0/specification/logs/data-model.md) |
| `session.id` | [Semantic conventions: session](https://github.com/open-telemetry/semantic-conventions/blob/v1.38.0/docs/registry/attributes/session.md) |
| `session.replay.*` names | Not standardized; a proposal to the client-side SIG. See [Design chosen](docs/research.md#design-chosen-for-sessionreplay). |
| `app.screen.click`, `app.widget.click`, `app.screen.*`, `app.widget.id` | [Semantic conventions, moved to the client-side registry](https://github.com/open-telemetry/semantic-conventions/blob/c5d086c70a51511cc290d562e1fb884a4cad9696/model/app/deprecated/events-deprecated.yaml#L55-L114) |
| Wireframe body | This module, format version `1`, modelled on rrweb and PostHog mobile wireframes ([research](docs/research.md)) |
| `session.replay.web` events | [rrweb event types](https://github.com/rrweb-io/rrweb/blob/f992c038f96f9321c03ba6ae1b256a8a6cd238ee/packages/types/src/index.ts), `@rrweb/record` 2.4.0 (MIT; bundled licenses in [`WebKit/script/THIRD_PARTY_NOTICES.md`](WebKit/script/THIRD_PARTY_NOTICES.md)), with the build-time patches in [`WebKit/script/PATCHES.md`](WebKit/script/PATCHES.md) |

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

[dd-touch]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/SessionReplayConfiguration.swift#L80
[dd-sensitive]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Recorder/Utilities/UIView+SessionReplay.swift#L12-L20
