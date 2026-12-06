# iOS session replay without screen recording

Session replay on iOS rebuilds what a user saw from periodic walks of the app's view tree (**wireframes**) or from masked screenshots, never from a screen recording. This guide compares how bitdrift, Datadog, Sentry, PostHog, Embrace, LogRocket and Splunk capture, encode, ship and play those frames, with rrweb as the web reference, and states the design **`SessionReplay`** takes from them.

![Vendor-by-stage grid: bitdrift, Datadog and rrweb walk a tree; Sentry, PostHog, LogRocket and Splunk capture pixels; Embrace has no visual replay; only Splunk ships over OTLP.](img/replay-landscape.svg)

Facts come from three research notes collected on 2026-12-05. Code links pin a commit; vendor pages are unversioned, so their text-fragment links are vendor claims as of that date. *Inferred* marks the notes' reading where no source states it; *not verified*, what they could not confirm.

## Description

### How capture works on iOS

Both methods start on the main thread: "accessing the application view hierarchy requires executing on the main thread" ([bitdrift `lib.rs`][bd-main]). A **view-tree walk** records each view's or layer's type, frame and, optionally, text and colour. A **screenshot** renders the window into a bitmap, then masks and encodes it.

- **bitdrift** walks `UIView.subviews` and, on iOS 26+, view-less `CALayer.sublayers`, and sends geometry that does "not include Personal Identifiable Information (PII) like text or images" ([docs][bd-pii]). A timer in its Rust core fires every 3 s (`"session_replay.screens.interval_ms", 3.seconds()`, [`runtime.rs`][bd-interval]) with no backpressure; a TODO proposes not to "ask platform layer for more screens until we receive the previous one" ([`lib.rs`][bd-todo]). No capture cost is published; a Lyft A/B test "Caused no increase in app hangs … on iOS" ([docs][bd-hangs]).
- **Datadog** walks the key window's `UIView` tree: "`/// **Note**: This is called on the main thread.`" ([`Recorder.swift`][dd-main]); diffing runs off main. Swizzled `CALayer.display`, `draw(in:)` and `layoutSublayers` trigger capture "at most once per minimum interval" ([`ScreenChangeScheduler.swift`][dd-sched]) of 0.1 s ([`RecordingComponents.swift`][dd-01]). Datadog claims "single screen capture takes 3 ms" ([docs][dd-3ms]) without naming the device. Its benchmark images show 7.78 % CPU overhead on a UIKit catalog and 15.95 % on a SwiftUI one, points or relative unstated ([`session_replay_performance.md`][dd-bench]). An experimental recorder, `compositionTreeRecording`, off by default, "uses the rendered layer tree as its primary source" for fidelity "in UIKit, SwiftUI, and React Native apps" ([`SessionReplayConfiguration.swift`][dd-layer]).
- **Sentry** walks the tree for mask rectangles, then renders a screenshot: "The render method is synchronous and must be called on the main thread" ([`SentryViewPhotographer.swift`][se-main]); masking and encoding run off main, at `frameRate: UInt = 1` ([`SentryReplayOptions.swift`][se-fps]). Sentry measures ~25 ms of main thread per capture on an iPhone 14 Pro ([docs][se-25ms]), and its code admits "Real masked screens commonly spend 60-90 ms there"; captures of 150 ms or more double the interval, up to 2 s ([`SentrySessionReplay.swift`][se-backoff]).
- **PostHog 4.x** screenshots with `drawHierarchy` "on the main thread, once the screen has settled" ([`PostHogSessionReplayConfig.swift`][ph-cfg]), at most once a second. No per-capture cost is published; its motion renderer "uses at most about 5% of the main thread" ([`CHANGELOG.md`][ph-5pct]). One user trace, not a vendor benchmark, shows a ~65 ms longest main-thread run ([PostHog/posthog-ios#1143][ph-1143]). PostHog removed off-main capture: "a frame could show content that had moved away from its mask" ([`CHANGELOG.md`][ph-offmain]).
- **LogRocket** (closed source) uses "view capture", the "only one part of the SDK that has to work on the main thread" ([docs][lr-main]). It promises to "never use more than 10% of main thread execution time in any given second" ([docs][lr-10pct]) and sets a hard per-capture limit, `viewCaptureTimeoutThreshold` = 100 (units unstated; milliseconds inferred), past which views "are captured as wireframes" ([docs][lr-timeout]). Its mix of structure and bitmaps is inferred from public types such as `singleBitmapCaptureLimit`.
- **Splunk** defaults to `RenderingMode.native`, which "Regularly captures the application screen" alongside a wireframe; `wireframeOnly` means "No user data is recorded" ([docs][sp-modes]). Its closed Cisco engine ([`Package.swift`][sp-pkg]) hides capture method, cadence and cost; none is verified.
- **Embrace** has no visual replay; a search of its iOS SDK for `drawHierarchy`, `layer.render` or `wireframe` finds nothing. Its "session replay" is "a time-based visualization of the entire user experience" ([blog][em-blog]), with taps as span events ([`TapCaptureService.swift`][em-tap]).
- **rrweb** serializes the DOM once, then records `MutationObserver` changes, aiming to "process as little as possible on the recording side" ([`docs/replay.md`][rr-principle]).

Published main-thread costs split by method: about 3 ms for Datadog's walk, 25–90 ms for Sentry's screenshot.

### Wire formats and byte rates

- **bitdrift** concatenates rectangles in painter's order, 5 to 9 bytes each: "The 4 most significant bits of the `type` (1st byte) is used as a mask indicating if [x, y, width, height] spans 2 bytes" ([`ReplayParsing.swift`][bd-format]). Frames carry no ids, text, colours or diffs, ride as bitdrift logs over gRPC, and "usually measure in the dozens of bytes" ([bitdrift.io][bd-dozens]). The SDK-wide "~250 bytes of upload network bandwidth per minute" ([docs][bd-250]) reflects on-device buffering that uploads only when a workflow flushes, not replay's cost (inferred). At 100 rectangles per frame the raw stream is about 10–18 KB/min (inferred arithmetic; rectangles per frame are unpublished).
- **Datadog** sends JSON records per RUM view segment. "Segment must always start with "meta" → "focus" → "full snapshot" records" ([`SnapshotProcessor.swift`][dd-segment]); later records are `adds`/`removes`/`updates` diffs against wireframes with ids that persist through the view ([`mutation-payload-schema.json`][dd-mutation]). Segments use zlib. Images travel as separate resources, uploaded once per process and named by a digest of "a greyscale image on a 100 pixels size maximum" ([`UIImage+SessionReplay.swift`][dd-md5]). Rate: "around 12 KB/s for data sent to the Datadog servers on iOS, and 1.22 KB/s on Android" ([docs][dd-12kb]), about 720 KB/min; the tenfold gap is unexplained.
- **Sentry** encodes masked frames as H.264 MP4 at 1 fps in 5 s segments, at 40 kbps by default in code (`bitrate = rawValue * 20_000 + 20_000`, [`SentryReplayOptions.swift`][se-bitrate]); the product docs say 75 kbps. Rate: 10 KB/s on an iPhone 14 Pro with full masking, median of 10 runs ([docs][se-10kb]), about 600 KB/min. Video gives "nearly 5x reduction in size" over five screenshots ([docs][se-5x]).
- **PostHog** wraps rrweb-shaped events in a `$snapshot` analytics event. In 4.x each full snapshot holds one WebP screenshot at `compressionQuality: CGFloat = 0.3` ([`UIImage+Util.swift`][ph-webp]); unchanged frames are dropped by hash. The 3.x nested `RRWireframe` tree ([`RRWireframe.swift`][ph3-wire]) went whole on every frame. No rate is published; a 2024 blog put screenshots at "around 20kb (each) before compression" ([blog][ph-20kb]).
- **LogRocket** keeps its format private: "We use a highly optimized wire format" ([docs][lr-wire]). Rate: "typically around 15KB a second" ([docs][lr-15kb]), about 0.9 MB/min, method unstated.
- **Splunk** emits one OTel log record per segment: event `session_replay_data`, body the engine's opaque binary blob, metadata in a JSON-string attribute `segmentMetadata` ([`SessionReplayDataEvent.swift`][sp-event]). No rate is published.
- **rrweb** emits JSON `{type, data, timestamp}` events; mutations carry `texts`, `attributes`, `removes` and `adds` ([`types/src/index.ts`][rr-mutation]). PostHog's mobile schema maps native screens onto it with wireframe types such as `text`, `placeholder` and `web_view` ([`mobile.types.ts`][ph-mobile]). rrweb publishes no recording sizes.

### Fidelity limits

**SwiftUI** decides fidelity for walkers. Datadog's support is off by default: "If this experimental support is not enabled, SwiftUI screens may appear blank or incomplete" ([docs][dd-swiftui]); when on, it reflects private renderer ivars whose key paths change at iOS 18.1 and 26 ([`UIHostingViewRecorder.swift`][dd-hosting]). PostHog 3.x skipped SwiftUI-rooted windows: "SwiftUI snapshot not supported, enable screenshotMode." ([`PostHogReplayIntegration.swift`][ph3-swiftui]). bitdrift matches private classes by name, `CGDrawingView` and `CGDrawingLayer` as labels and `_UIShapeHitTestingView` as a button ([`ReplayCommonCategorizer.swift`][bd-swiftui]), and had to ship "Session Replay now correctly captures SwiftUI views on iOS 26." ([`CHANGELOG.md`][bd-ios26]). LogRocket reports "SwiftUI text is generally captured as part of the rendered view or bitmap" ([docs][lr-swiftui]).

**Out-of-process content** reaches walkers only as a frame. bitdrift skips `UIRemoteKeyboardWindow` and draws the keyboard host as one `.keyboard` rectangle ([`Replay.swift`][bd-kbd]); PostHog's schema models the keyboard as a custom event with its frame ([`mobile.types.ts`][ph-kbd]). A `WKWebView` becomes one opaque `.webview` rectangle at bitdrift ([source][bd-web]); Datadog and LogRocket fill it only when their web SDK runs inside the page ([`WKWebViewRecorder.swift`][dd-web], [docs][lr-web]); Sentry always redacts it ([`SentryUIRedactBuilder.swift`][se-always]).

**Custom drawing** is lost to walkers: Datadog lists "Views that use direct canvas drawing" ([docs][dd-canvas]) among unsupported content, and PostHog/posthog-ios#907 says its wireframe drew a "colored box for any view type it didn't recognize". Screenshots keep it.

**Animations** suffer at low rates. bitdrift reads `view.frame`, the model layer, so mid-animation frames show the end state (inferred from [`Replay.swift`][bd-anim]). Sentry defers capture during animations, and at 1 fps transitions cannot be reconstructed (notes' reading).

### Privacy masking defaults

- **Datadog**: text and images `.maskAll`, touches `.hide` ([`SessionReplayConfiguration.swift`][dd-defaults]). Sensitive text always gets `FixLengthMaskObfuscator`; static text gets `SpacePreservingMaskObfuscator` ([`PrivacyLevel.swift`][dd-obf]).
- **Sentry**: `maskAllText: Bool = true`, `maskAllImages: Bool = true` ([`SentryRedactOptions.swift`][se-mask]). The unmasked bitmap briefly exists in memory before masking (inferred).
- **PostHog**: `maskAllTextInputs = true` ("Enable masking of all text and text input fields"), `maskAllImages = true` ([`PostHogSessionReplayConfig.swift`][ph-mask]); secure text is always masked. 3.x replaced each character with `*`.
- **bitdrift**: nothing to mask, since no text, colour or pixel leaves the device; rectangle widths still reveal string length (inferred).
- **LogRocket**: text is captured by default, `textSanitizer: LogRocket.SanitizerType = .none` in the public interface; the secure-field default on iOS is not verified.
- **Splunk**: `UITextView`, `UITextField` and `WKWebView` are sensitive by default and "hidden locally on the device" ([`API-1.0-SessionReplayModuleSensitivity.swift`][sp-mask]).
- **rrweb** core: `maskAllInputs: false`, passwords masked ([`guide.md`][rr-mask]); Grafana Faro masks all text by default.

### Sessions, sampling and transport

- **Datadog** samples replay on top of RUM, deterministically per session: "applied in addition to the RUM session sample rate" ([`SessionReplayConfiguration.swift`][dd-sample]).
- **Sentry** defaults `sessionSampleRate` and `onErrorSampleRate` to `0` ([`SentryReplayOptions.swift`][se-sample]); error mode keeps a 30 s buffer. Transport is a gzip Sentry envelope.
- **PostHog** records every session unless configured: "Sampling is deterministic based on the session ID" ([`PostHogSessionReplayConfig.swift`][ph-sample]). Every `$snapshot` carries `$session_id` and goes to `/s/`.
- **bitdrift** creates "a UUID session ID for the current process" ([docs][bd-session]) and does not sample per session: logs fill an on-device ring buffer that "starts replacing the oldest stored telemetry" when full ([docs][bd-ring]), and workflows decide what to flush.
- **Splunk** records 20 % of sessions (`config.samplingRate ?? 0.2`, [`SplunkRum+Modules.swift`][sp-sample]) and exports OTLP/HTTP JSON through its own background exporter.
- **Embrace** stamps `session.id` "on every span and log" ([`CommonSemantics.swift`][em-session]).
- **LogRocket** uses a proprietary session over HTTPS; iOS sampling is not documented.

### Why PostHog dropped wireframe mode

[PostHog/posthog-ios#907][ph-907], merged 2026-10-09, removed wireframe capture, for these stated reasons:

> "**Wireframe skipped SwiftUI-rooted apps completely.** It logged "SwiftUI snapshot not supported, enable screenshotMode." and recorded nothing."
> "**Wireframe leaks `ph-no-capture` containers.** ... a tagged plain `UIView` still has its children's text serialized."
> "**It halves the replay code we maintain.** One capture path instead of two."
> "**Cost:** more bandwidth and CPU per frame. Unchanged frames are now deduplicated, which wireframe frames never were."

[PostHog/posthog-ios#973][ph-973] then deleted `screenshotMode`, shipped in 4.0.0 as "always record session replay as masked screenshots, which shows custom-drawn content and uses more bandwidth and CPU than wireframes" ([`CHANGELOG.md`][ph-4]). SwiftUI coverage and mask inheritance killed the mode, not bytes.

### OpenTelemetry state of the art

**No replay convention exists.** The one open proposal, [semantic-conventions#3592][sc-3592], says "The goal is not to standardize full session replay", and its author adds "I am **not** proposing: a new `replay.*` namespace ... full session replay payloads" ([comment][sc-3592c]). [opentelemetry-browser#32][ob-32], "Consider session replay using the rrweb library", has been open since 2023-12-27 with only +1 comments.

**`app.*` and `session.*` belong to another registry.** Core semconv lists them under "Namespaces owned by other registries": "New attributes, metrics, events, spans, and entities in these namespaces MUST be defined in the owning registry, not in this repository" ([`naming.md`][sc-owned]), merged in [semantic-conventions#4306][sc-4306]. The owner, semantic-conventions-client-side, holds only `browser`, `device` and `enduser` today; moving `session` and `app` is open in [semantic-conventions-client-side#48][cs-48]. `session.id` is therefore deprecated in core and not yet published in its new home. Custom names should not borrow them either: "It is not recommended to use existing OpenTelemetry semantic convention namespace as a prefix" ([`naming.md`][sc-prefix]).

**Vendors on OTLP put the payload in the body.** Splunk iOS sends a binary body; Elastic's draft names `elastic.replay.event` with body "string: the rrweb event JSON, or one chunk of it" and 256 KiB chunks ([design][el-design]). Grafana Faro uses its own protocol.

**The Swift SDK cannot carry bytes.** `AttributeValue` in `opentelemetry-swift-core` has no bytes case ([`AttributeValue.swift`][oc-attr]), though OTLP defines `bytes bytes_value = 7;` ([`common.proto`][op-bytes]). Splunk works around it: "In order to support log record binary body, we bypass processors-exporters chain" ([`OTLPSessionReplayEventProcessor.swift`][sp-bypass]).

**Body and attributes have different limits.** SDK attribute limits "do not apply to values within other data structures such as `LogRecord.Body`" ([spec][spec-body]); `OTEL_LOGRECORD_ATTRIBUTE_VALUE_LENGTH_LIMIT` defaults to no limit and the count limit to 128 ([spec][spec-env]).

**Backends cap line size.** Loki's `max_line_size` defaults to `256KB`, and "Any log line exceeding this limit will be discarded" unless truncation is set ([`limits.go`][loki-line]). Its OTLP ingest makes the body the line (`Line: log.Body().AsString()`, [`otlp.go`][loki-otlp]), and attributes become structured metadata capped at `64kb` ([`limits.go`][loki-meta]). "By default, Grafana Cloud Logs drops all log lines that exceed the maximum log line size, 256KB" ([docs][gc-256]). Other ceilings: the Collector's OTLP/gRPC receiver inherits grpc-go's 4 MiB default ([`server.go`][grpc-4]), its OTLP/HTTP receiver allows 20 MiB ([`config.md`][col-20]), and Datadog's Logs API states "Maximum size for a single log: 1MB" ([docs][dd-1mb]). Datadog's per-request limit for OTLP logs is not verified.

**Event names identify structure.** "This name SHOULD uniquely identify the event structure (both attributes and body)" ([`data-model.md`][spec-event]).

**opentelemetry-swift already has sessions.** `SessionLogRecordProcessor` stamps `session.id` on every log record ([source][os-session]).

### Comparison

| Vendor | Capture | Format | Bytes/min, as published | Text masked by default | OTel-native |
| --- | --- | --- | --- | --- | --- |
| bitdrift | View-tree walk | Binary rectangles in a protobuf log | none; "dozens of bytes" per frame | nothing captured | No |
| Datadog | View-tree walk | Wireframe JSON + diffs, zlib | 12 KB/s (≈720 KB/min) | Yes | No |
| Sentry | Screenshot | H.264 MP4 | 10 KB/s (≈600 KB/min) | Yes | No |
| PostHog 4.x | Screenshot | rrweb JSON + WebP | not published | Yes | No |
| Embrace | none | — | — | — | Yes (no replay) |
| LogRocket | View capture + bitmaps | not published | 15 KB/s (≈900 KB/min) | No | No |
| Splunk | Screenshot + wireframe | Opaque blob in an OTLP log body | not published | Text fields and web views | Yes |
| rrweb (web) | DOM serialization | JSON events | not published | Passwords only | No; Elastic, Splunk wrap it |

## Design chosen for SessionReplay

Measured cost is in the [module README](../README.md#cost); the [eval harness](../../../../Examples/SessionReplayPlayer/eval/README.md) scores fidelity against screen recordings.

1. **Capture by walking the `CALayer` tree on the main thread, producing wireframes; no screenshots, no video.** The walk reads presentation layers, so animations show mid-flight. Walks run at most every 0.25 s, back off to 2 s when the screen is unchanged, and stop at 2 % of main-thread time. *Why:* a walk costs about 3 ms at Datadog against 25–90 ms for Sentry's screenshot. Datadog is moving to the rendered layer tree for SwiftUI fidelity; bitdrift's model-layer reads miss animations; PostHog found off-main capture drifts from its masks. The 0.25 s floor sits between Datadog's 0.1 s and the 1 s of Sentry and PostHog; 2 s matches Sentry's backoff ceiling; 2 % undercuts PostHog's 5 % and LogRocket's 10 %.
2. **Emit each frame as an OTel log record through the app's `LoggerProvider`.** Scope `io.opentelemetry.sessionreplay`; events `session.replay.snapshot`, `session.replay.mutation` and `session.replay.resource`; body a compact JSON string of rrweb/PostHog-shaped wireframes (`id`, kind, frame, colours, text); attributes `session.id` from the Sessions module, `session.replay.format` = `"wireframe"`, `session.replay.version` = `1` and `session.replay.sequence`. Mutations diff against the last frame; a full snapshot goes out at least every 60 s and whenever a diff would be larger. *Why:* Splunk and Elastic carry replay in the body, where attribute limits do not apply. With no bytes body in the Swift SDK, a string body keeps the app's own processors and exporters, which Splunk bypassed. One event name per body structure follows the spec; `SessionLogRecordProcessor` supplies `session.id`. Diffs follow Datadog's `adds`/`removes`/`updates`, not PostHog's never-deduplicated full trees. Periodic full snapshots let a reader start mid-stream, as Datadog segments and rrweb checkouts do; the sequence exposes loss, as Elastic's does.
3. **Leave wire compression to the OTLP/HTTP exporter's gzip.** *Why:* rrweb recommends compressing whole sessions over per-event packing for "a more efficient compression ratio" ([`optimize-storage.md`][rr-compress]); Elastic warns that packed bodies over OTLP/JSON "inflate through escaping, which can cancel the compression"; base64 for a bytes body adds about a third (inferred).
4. **Mask all text by default, keeping its length; mask secure fields at a fixed length; draw images as placeholders; record no touches by default.** Opt-in image content sends each image once per session as a downscaled `session.replay.resource` record referenced by content hash. Secure means secure entry or a password, one-time-code or credit-card content type, and an input's subviews take its role. `mask`, `unmask` and `hide` overrides apply to a UIKit view or, through a nested hosting controller, a SwiftUI view. *Why:* Datadog, Sentry and PostHog mask text and images by default; LogRocket is the outlier. Kept length matches Datadog's `SpacePreservingMaskObfuscator` and PostHog 3.x's `*`, though widths reveal string length (inferred); for sensitive fields Datadog switches to `FixLengthMaskObfuscator`, which always emits `"***"` ([`TextObfuscator.swift`][dd-fixmask]), and its sensitive set adds email, phone and address types to passwords, codes and card numbers ([`UIView+SessionReplay.swift`][dd-sensitive]). Datadog hides touches by default, `touchPrivacyLevel: TouchPrivacyLevel = .hide` ([`SessionReplayConfiguration.swift`][dd-touch]), and a tap stream over a custom PIN pad spells out its code, which replay can't tell from other buttons, so touches are off by default here too and dropped while a secure field edits. The system keyboard is out of process: in the privacy eval its key taps typed text yet produced no touch sample. Datadog's per-view overrides and its SwiftUI `SessionReplayPrivacyView` hosting approach ([source][dd-privacyview]) and PostHog's `ph-no-capture` marker ([`PostHogInlineMask.swift`][ph-nocapture]) shaped the override API. Hash-keyed, upload-once images copy Datadog's resources.
5. **Draw out-of-process content (keyboard, `WKWebView`, remote views) as labelled placeholders.** *Why:* that content renders outside the app's tree. bitdrift draws `.keyboard` and `.webview` rectangles, PostHog's schema has `placeholder` and `web_view` types, and Datadog labels unsupported views.
6. **Read SwiftUI text from each hosting view's last display list, and rasterized SwiftUI text from RenderBox glyph names; never from pixels or accessibility.** *Why:* SwiftUI `Text` is a `CGDrawingLayer` with bitmap `contents` and no string; LogRocket reports text arrives "as part of the rendered view or bitmap", and bitdrift maps `CGDrawingView` to a label-sized rectangle. The first eval measured what bars cost: SwiftUI text recall 0.02 on Settings and screen agreement 0 on every SwiftUI screen. Three in-process sources were probed on iOS 27:
   - *Accessibility:* hosting views report no elements until automation accessibility is switched on with `_AXSSetAutomationEnabled` from `libAccessibility.dylib`. That switch is process-wide, changes the app's behaviour, and merges each row into one element ("Service Name, HackerNewsDemo"). Rejected.
   - *Display list:* the hosting view's renderer keeps the list it last drew. Datadog reaches the renderer at `["_base", "viewGraph", "renderer"]` on iOS 26, `["_base", "renderer"]` from 18.1 and `["renderer"]` before ([`UIHostingViewRecorder.swift`][dd-hosting]), then `lastList = try reflector.descendant("lastList")` ([`DisplayList+Reflection.swift`][dd-lastlist]), whose text content holds a `StringDrawing` read through `storage = try reflector.descendant("storage")` ([`Text+Reflection.swift`][dd-storage]). On iOS 27 the same path works and the attributed string sits in the drawing's superclass, so the reader searches superclass mirrors. Each item's frame is relative to its enclosing effect, so origins accumulate down the tree. Chosen.
   - *RenderBox drawings:* SwiftUI rasterizes text under some effects, such as a sheet's vibrancy filter, into a `.drawing` item. Datadog renders those as images, "We treat `drawing` as bundled images" ([`SwiftUIWireframesBuilder.swift`][dd-drawing]), which ships pixels and defeats text masking. The drawing's `debugDescription` lists its glyphs by name, `(font "name(.SFUI-Bold)") (glyphs "\A \space \s \h \e \e \t")`, with the size in its transform, so replay parses those into text. Chosen as the fallback for drawings.

   Both readers return `nil` when the private shape differs, so a new SwiftUI degrades to bars rather than crashing. The runs are ordinary text wireframes: masking applies unchanged. In the [second eval](eval/thesis-swiftui-text.md), text recall rose to 0.91 on Settings, 0.70 on the sheet and 1.00 on SwiftUI Shapes, and screen agreement to 1.00, 0.94 and 0.85. Reading cost 0.81 ms more per walk, most of it reflection metadata built once per type per process.
7. **Name replay `session.replay.*`, as a proposal to the client-side SIG.** Billy chose the namespace on 2026-12-06, "because it will be grouped by session.id": every replay record carries `session.id`, and a player rebuilds one session's records in `session.replay.sequence` order, so replay belongs with the session rather than the app. The events are `session.replay.snapshot`, `session.replay.mutation` and `session.replay.resource`, and the attributes are `session.replay.format`, `session.replay.version` and `session.replay.sequence`. The instrumentation scope stays `io.opentelemetry.sessionreplay`.
   - *Status of the namespace.* Core semconv lists `session.*` and `app.*` under "Namespaces owned by other registries", where new definitions "MUST be defined in the owning registry" ([`naming.md`][sc-owned]). It deprecated `session.id` with the note "Moved to the OpenTelemetry Client-Side semantic conventions repository" ([`registry-deprecated.yaml`][sc-session-moved]). The new owner is `client-side-dev/0.1.0-dev`, with `stability: development` ([`manifest.yaml`][cs-manifest]), and it defines only `browser`, `device` and `enduser` so far. Neither `session.*` nor `app.*` has a published home yet. Until the client-side SIG accepts `session.replay.*`, these names are a proposal, not a convention, and they break the "MUST" above, as any name in a moved namespace would.
   - *No replay convention to adopt.* [semantic-conventions#3592][sc-3592], still open and untriaged, proposes "log-based replay-adjacent" events for native apps. It keeps them out of a replay namespace ("Avoid introducing a new signal or "replay" category") and excludes "full view hierarchy" capture, which is what the wireframe body is. So `session.replay.*` needs its own proposal. [opentelemetry-browser#32][ob-32], rrweb for the browser, has been open since 2023.
   - *Standard names reused.* Snapshots and mutations carry `app.screen.name` from the `Screen` instrumentation's current screen, when that module is installed. Replay reads the screen from the module's change notification by name, so it takes no dependency. Completed taps are `app.screen.click` events, or `app.widget.click` when the tapped view has an accessibility identifier. They carry `app.screen.coordinate.x` and `.y`, because "The location of the click event MUST be provided in absolute screen pixels" ([`events-deprecated.yaml`][sc-click]). The mutation body keeps its raw touch samples (`tch`: down, move and up) because the player draws gestures from them and no convention covers drags. The eval also aligns on their touch-down times. `app.widget.name` is left unset, because the visible label would bypass text masking.
   - *Alternatives.* `app.replay.*` was the first choice and was replaced the same day. The names would have sat with `app.screen.*`, but replay is a per-session stream, not an app property. A project prefix, as Elastic uses with `elastic.replay.*`, complies today and costs a rename later: "We rename once the Browser SIG defines replay" ([design][el-name]). The fork has no consumers, so the rename shipped with no alias.

## Related

- [`SessionReplay` README](../README.md) and [eval thesis](eval/thesis.md)
- Datadog: [dd-sdk-ios `DatadogSessionReplay`][rel-dd], [rum-events-format mobile replay schemas][rel-ddschema], [mobile replay performance][dd-3ms]
- Sentry: [sentry-cocoa session replay][rel-se], [iOS performance overhead][se-10kb]
- PostHog: [posthog-ios replay][rel-ph], [mobile replay docs][rel-phdocs], [mobile wireframe types][ph-mobile]
- bitdrift: [capture-sdk replay][rel-bd], [performance measurements][bd-250]
- Embrace: [embrace-apple-sdk][rel-em]
- LogRocket: [mobile SDK performance impact][lr-main], [iOS SDK 3.0][lr-10pct]
- Splunk: [splunk-otel-ios][rel-sp], [record iOS sessions][sp-modes]
- rrweb: [rrweb][rel-rr], [Elastic EDOT browser replay design][el-design], [Grafana Faro replay][rel-faro]
- OpenTelemetry: [semantic-conventions-client-side][rel-cs], [opentelemetry-swift Sessions][rel-os], [logs data model][spec-event]

[bd-main]: https://github.com/bitdriftlabs/shared-core/blob/6b7297529fc612092e3aec2d8267b8993f28f887/bd-session-replay/src/lib.rs#L39-L45
[bd-pii]: https://docs.bitdrift.io/sdk/features/automatic-instrumentation.html#:~:text=do%20not%20include%20Personal%20Identifiable%20Information
[bd-interval]: https://github.com/bitdriftlabs/shared-core/blob/6b7297529fc612092e3aec2d8267b8993f28f887/bd-runtime/src/runtime.rs#L858-L872
[bd-todo]: https://github.com/bitdriftlabs/shared-core/blob/6b7297529fc612092e3aec2d8267b8993f28f887/bd-session-replay/src/lib.rs#L117-L120
[bd-hangs]: https://docs.bitdrift.io/sdk/performance-measurements.html#:~:text=Caused%20no%20increase%20in
[bd-format]: https://github.com/bitdriftlabs/capture-sdk/blob/903e57d4e2d25b34035346788734936765f6f882/platform/swift/source/replay/ReplayParsing.swift#L11-L49
[bd-dozens]: https://bitdrift.io/feature/replay#:~:text=usually%20measure%20in%20the%20dozens%20of%20bytes
[bd-250]: https://docs.bitdrift.io/sdk/performance-measurements.html#:~:text=250%20bytes%20of%20upload%20network%20bandwidth%20per%20minute
[bd-swiftui]: https://github.com/bitdriftlabs/capture-sdk/blob/903e57d4e2d25b34035346788734936765f6f882/platform/swift/source/replay/ReplayCommonCategorizer.swift#L29-L32
[bd-ios26]: https://github.com/bitdriftlabs/capture-sdk/blob/903e57d4e2d25b34035346788734936765f6f882/CHANGELOG.md#L690
[bd-kbd]: https://github.com/bitdriftlabs/capture-sdk/blob/903e57d4e2d25b34035346788734936765f6f882/platform/swift/source/replay/Replay.swift#L13
[bd-web]: https://github.com/bitdriftlabs/capture-sdk/blob/903e57d4e2d25b34035346788734936765f6f882/platform/swift/source/replay/UIKitCategorizer/WKWebView%2BReplayUIKitIdentifiable.swift#L11-L15
[bd-anim]: https://github.com/bitdriftlabs/capture-sdk/blob/903e57d4e2d25b34035346788734936765f6f882/platform/swift/source/replay/Replay.swift#L114-L116
[bd-session]: https://docs.bitdrift.io/sdk/features/session-management.html#:~:text=creates%20a%20UUID%20session%20ID
[bd-ring]: https://docs.bitdrift.io/sdk/technical-deep-dive.html#:~:text=As%20the%20buffer%20gets%20full
[dd-main]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Recorder/Recorder.swift#L127-L130
[dd-sched]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Utilities/Schedulers/ScreenChangeScheduler.swift#L11-L17
[dd-01]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Feature/RecordingComponents.swift#L89
[dd-3ms]: https://docs.datadoghq.com/session_replay/mobile/app_performance/#:~:text=single%20screen%20capture%20takes%203%20ms
[dd-bench]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/docs/session_replay_performance.md#L5-L14
[dd-layer]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/SessionReplayConfiguration.swift#L117-L123
[dd-segment]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Processor/SnapshotProcessor.swift#L101-L127
[dd-mutation]: https://github.com/DataDog/rum-events-format/blob/3714d412ac7b4e890add3c94df2d32ea4e51eda1/schemas/session-replay/mobile/mutation-payload-schema.json
[dd-md5]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Recorder/Utilities/UIImage+SessionReplay.swift#L19-L40
[dd-12kb]: https://docs.datadoghq.com/session_replay/mobile/app_performance/#:~:text=average%20bandwidth%20usage%20of%20around%2012%20KB%2Fs
[dd-swiftui]: https://docs.datadoghq.com/session_replay/mobile/troubleshooting/#:~:text=SwiftUI%20is%20supported%20through%20an%20experimental%20feature
[dd-hosting]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Recorder/ViewTreeSnapshotProducer/ViewTreeSnapshot/NodeRecorders/UIHostingViewRecorder.swift#L26-L32
[dd-lastlist]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Recorder/ViewTreeSnapshotProducer/ViewTreeSnapshot/NodeRecorders/SwiftUI/DisplayList+Reflection.swift#L43
[dd-storage]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Recorder/ViewTreeSnapshotProducer/ViewTreeSnapshot/NodeRecorders/SwiftUI/Text+Reflection.swift#L18-L21
[dd-drawing]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Recorder/ViewTreeSnapshotProducer/ViewTreeSnapshot/NodeRecorders/SwiftUI/SwiftUIWireframesBuilder.swift#L219-L220
[dd-web]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Recorder/ViewTreeSnapshotProducer/ViewTreeSnapshot/NodeRecorders/WKWebViewRecorder.swift#L30
[dd-canvas]: https://docs.datadoghq.com/session_replay/mobile/troubleshooting/#:~:text=Views%20that%20use%20direct%20canvas%20drawing
[dd-fixmask]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Processor/Privacy/TextObfuscator.swift#L46-L50
[dd-sensitive]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Recorder/Utilities/UIView+SessionReplay.swift#L12-L20
[dd-touch]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/SessionReplayConfiguration.swift#L80
[dd-privacyview]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/SessionReplayPrivacyView.swift
[ph-nocapture]: https://github.com/PostHog/posthog-ios/blob/d129c025b52c1d7eb0b25a1785aa96c17fa28956/PostHog/Replay/PostHogInlineMask.swift#L6
[dd-defaults]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/SessionReplayConfiguration.swift#L31-L44
[dd-obf]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/Recorder/PrivacyLevel.swift#L18-L55
[dd-sample]: https://github.com/DataDog/dd-sdk-ios/blob/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay/Sources/SessionReplayConfiguration.swift#L21-L29
[dd-1mb]: https://docs.datadoghq.com/api/latest/logs/#:~:text=Maximum%20size%20for%20a%20single%20log
[se-main]: https://github.com/getsentry/sentry-cocoa/blob/88c27122a67916d26ece8ae0cc4cab21c189e8e4/Sources/Swift/Core/Tools/ViewCapture/SentryViewPhotographer.swift#L72-L86
[se-fps]: https://github.com/getsentry/sentry-cocoa/blob/88c27122a67916d26ece8ae0cc4cab21c189e8e4/Sources/Swift/Integrations/SessionReplay/SentryReplayOptions.swift#L28
[se-25ms]: https://docs.sentry.io/platforms/apple/guides/ios/session-replay/performance-overhead/#:~:text=Main%20Thread%20Time
[se-backoff]: https://github.com/getsentry/sentry-cocoa/blob/88c27122a67916d26ece8ae0cc4cab21c189e8e4/Sources/Swift/Integrations/SessionReplay/SentrySessionReplay.swift#L643-L662
[se-bitrate]: https://github.com/getsentry/sentry-cocoa/blob/88c27122a67916d26ece8ae0cc4cab21c189e8e4/Sources/Swift/Integrations/SessionReplay/SentryReplayOptions.swift#L38-L56
[se-10kb]: https://docs.sentry.io/platforms/apple/guides/ios/session-replay/performance-overhead/#:~:text=Network%20Bandwidth
[se-5x]: https://docs.sentry.io/product/session-replay/mobile/performance-overhead/#:~:text=nearly%205x%20reduction%20in%20size
[se-always]: https://github.com/getsentry/sentry-cocoa/blob/88c27122a67916d26ece8ae0cc4cab21c189e8e4/Sources/Swift/Core/Tools/ViewCapture/SentryUIRedactBuilder.swift#L201-L210
[se-mask]: https://github.com/getsentry/sentry-cocoa/blob/88c27122a67916d26ece8ae0cc4cab21c189e8e4/Sources/Swift/Core/Protocol/SentryRedactOptions.swift#L27-L31
[se-sample]: https://github.com/getsentry/sentry-cocoa/blob/88c27122a67916d26ece8ae0cc4cab21c189e8e4/Sources/Swift/Integrations/SessionReplay/SentryReplayOptions.swift#L12-L13
[ph-cfg]: https://github.com/PostHog/posthog-ios/blob/d129c025b52c1d7eb0b25a1785aa96c17fa28956/PostHog/Replay/PostHogSessionReplayConfig.swift#L10-L38
[ph-5pct]: https://github.com/PostHog/posthog-ios/blob/d129c025b52c1d7eb0b25a1785aa96c17fa28956/CHANGELOG.md#L245
[ph-1143]: https://github.com/PostHog/posthog-ios/issues/1143#:~:text=Longest%20PostHog%20run%20on%20main
[ph-offmain]: https://github.com/PostHog/posthog-ios/blob/d129c025b52c1d7eb0b25a1785aa96c17fa28956/CHANGELOG.md#L184
[ph-webp]: https://github.com/PostHog/posthog-ios/blob/d129c025b52c1d7eb0b25a1785aa96c17fa28956/PostHog/Replay/UIImage+Util.swift#L13-L16
[ph3-wire]: https://github.com/PostHog/posthog-ios/blob/a4deb7222130189d7cab89682fd3475ee0ed6e2d/PostHog/Replay/RRWireframe.swift#L14-L41
[ph-20kb]: https://posthog.com/blog/mobile-session-replay#:~:text=Screenshots%20now%20tend%20to%20be%20around%2020kb
[ph-mobile]: https://github.com/PostHog/posthog/blob/bb1637d9146321ac52f546f97d9f15f231da065e/common/replay-shared/src/mobile/mobile.types.ts#L67-L78
[ph3-swiftui]: https://github.com/PostHog/posthog-ios/blob/a4deb7222130189d7cab89682fd3475ee0ed6e2d/PostHog/Replay/PostHogReplayIntegration.swift#L1802-L1805
[ph-kbd]: https://github.com/PostHog/posthog/blob/bb1637d9146321ac52f546f97d9f15f231da065e/common/replay-shared/src/mobile/mobile.types.ts#L374-L399
[ph-mask]: https://github.com/PostHog/posthog-ios/blob/d129c025b52c1d7eb0b25a1785aa96c17fa28956/PostHog/Replay/PostHogSessionReplayConfig.swift#L46-L64
[ph-sample]: https://github.com/PostHog/posthog-ios/blob/d129c025b52c1d7eb0b25a1785aa96c17fa28956/PostHog/Replay/PostHogSessionReplayConfig.swift#L124-L135
[ph-907]: https://github.com/PostHog/posthog-ios/pull/907#:~:text=Wireframe%20skipped%20SwiftUI-rooted%20apps%20completely
[ph-973]: https://github.com/PostHog/posthog-ios/pull/973
[ph-4]: https://github.com/PostHog/posthog-ios/blob/d129c025b52c1d7eb0b25a1785aa96c17fa28956/CHANGELOG.md#L160-L169
[lr-main]: https://docs.logrocket.com/docs/performance-impact-of-the-mobile-sdk#:~:text=There%E2%80%99s%20only%20one%20part%20of%20the%20SDK%20that%20has%20to%20work%20on%20the%20main%20thread
[lr-10pct]: https://docs.logrocket.com/reference/ios-sdk-30#:~:text=never%20use%20more%20than%2010%25%20of%20main%20thread
[lr-timeout]: https://docs.logrocket.com/docs/performance-impact-of-the-mobile-sdk#:~:text=hard%20time%20limit%20on%20view%20captures
[lr-wire]: https://docs.logrocket.com/docs/performance-impact-of-the-mobile-sdk#:~:text=highly%20optimized%20wire%20format
[lr-15kb]: https://docs.logrocket.com/docs/performance-impact-of-the-mobile-sdk#:~:text=typically%20around%2015KB%20a%20second
[lr-swiftui]: https://docs.logrocket.com/reference/swiftui#:~:text=generally%20captured%20as%20part%20of%20the%20rendered%20view%20or%20bitmap
[lr-web]: https://docs.logrocket.com/reference/webviews-on-ios#:~:text=The%20web%20SDK%20is%20initialized%20in%20the%20rendered%20web%20page
[sp-modes]: https://help.splunk.com/en/splunk-observability-cloud/monitor-end-user-experience/real-user-monitoring/replay-user-sessions/record-ios-sessions#:~:text=The%20representation%20of%20the%20recording%20is%20in%20JSON%20format
[sp-pkg]: https://github.com/signalfx/splunk-otel-ios/blob/a77fa235402c800a37a38dfbf78e0ecec734bdb8/Package.swift#L763-L767
[sp-event]: https://github.com/signalfx/splunk-otel-ios/blob/a77fa235402c800a37a38dfbf78e0ecec734bdb8/SplunkAgent/Sources/SplunkAgent/Agent/Events/Events/SessionReplayDataEvent.swift#L25-L90
[sp-mask]: https://github.com/signalfx/splunk-otel-ios/blob/a77fa235402c800a37a38dfbf78e0ecec734bdb8/SplunkAgent/Sources/SplunkAgent/Public%20API/Modules/Session%20Replay/Public%20API/API-1.0-SessionReplayModuleSensitivity.swift#L31-L35
[sp-sample]: https://github.com/signalfx/splunk-otel-ios/blob/a77fa235402c800a37a38dfbf78e0ecec734bdb8/SplunkAgent/Sources/SplunkAgent/Agent/Modules/SplunkRum%2BModules.swift#L136
[sp-bypass]: https://github.com/signalfx/splunk-otel-ios/blob/a77fa235402c800a37a38dfbf78e0ecec734bdb8/SplunkOpenTelemetry/Sources/SplunkOpenTelemetry/Log%20Event%20Processors/OTLPSessionReplayEventProcessor.swift#L25-L31
[em-blog]: https://embrace.io/blog/session-replay-a-debugging-superpower-in-mobile-games/#:~:text=time-based%20visualization%20of%20the%20entire%20user%20experience
[em-tap]: https://github.com/embrace-io/embrace-apple-sdk/blob/6756dbeb03b44c7b2ba73d8867fe0b3e4bf3f67e/Sources/EmbraceCore/Capture/UX/Tap/TapCaptureService.swift#L92-L110
[em-session]: https://github.com/embrace-io/embrace-apple-sdk/blob/6756dbeb03b44c7b2ba73d8867fe0b3e4bf3f67e/Sources/EmbraceSemantics/CommonSemantics.swift#L14-L24
[rr-principle]: https://github.com/rrweb-io/rrweb/blob/15f2a02c452ad121570e6624d70e983bc21a6155/docs/replay.md?plain=1#L3
[rr-mutation]: https://github.com/rrweb-io/rrweb/blob/15f2a02c452ad121570e6624d70e983bc21a6155/packages/types/src/index.ts#L372-L418
[rr-mask]: https://github.com/rrweb-io/rrweb/blob/15f2a02c452ad121570e6624d70e983bc21a6155/guide.md?plain=1#L176-L186
[rr-compress]: https://github.com/rrweb-io/rrweb/blob/15f2a02c452ad121570e6624d70e983bc21a6155/docs/recipes/optimize-storage.md?plain=1#L100-L104
[sc-3592]: https://github.com/open-telemetry/semantic-conventions/issues/3592
[sc-3592c]: https://github.com/open-telemetry/semantic-conventions/issues/3592#issuecomment-4527428999
[ob-32]: https://github.com/open-telemetry/opentelemetry-browser/issues/32
[sc-owned]: https://github.com/open-telemetry/semantic-conventions/blob/c5d086c70a51511cc290d562e1fb884a4cad9696/docs/general/naming.md?plain=1#L231-L249
[sc-4306]: https://github.com/open-telemetry/semantic-conventions/pull/4306
[cs-48]: https://github.com/open-telemetry/semantic-conventions-client-side/pull/48
[sc-prefix]: https://github.com/open-telemetry/semantic-conventions/blob/c5d086c70a51511cc290d562e1fb884a4cad9696/docs/general/naming.md?plain=1#L185-L204
[sc-session-moved]: https://github.com/open-telemetry/semantic-conventions/blob/c5d086c70a51511cc290d562e1fb884a4cad9696/model/session/deprecated/registry-deprecated.yaml#L4-L8
[cs-manifest]: https://github.com/open-telemetry/semantic-conventions-client-side/blob/623fc394ded94f5a27a68d67c43c75c8664c70c3/model/manifest.yaml#L4-L6
[sc-click]: https://github.com/open-telemetry/semantic-conventions/blob/c5d086c70a51511cc290d562e1fb884a4cad9696/model/app/deprecated/events-deprecated.yaml#L55-L85
[el-name]: https://github.com/elastic/elastic-otel-rum-js/blob/f84eb820a953eae97f38857498ad1b5279ef370a/design/session-replay.md?plain=1#L12-L17
[el-design]: https://github.com/elastic/elastic-otel-rum-js/blob/f84eb820a953eae97f38857498ad1b5279ef370a/design/session-replay.md?plain=1#L21-L47
[oc-attr]: https://github.com/open-telemetry/opentelemetry-swift-core/blob/b0b9398b6cce0bf040736a712b7307217ffe5a73/Sources/OpenTelemetryApi/Common/AttributeValue.swift#L9-L19
[op-bytes]: https://github.com/open-telemetry/opentelemetry-proto/blob/ecc4a208ffff407fe3d29740ae7cc7f998e4a9d0/opentelemetry/proto/common/v1/common.proto#L38
[spec-body]: https://github.com/open-telemetry/opentelemetry-specification/blob/7394f2119f3bf3708b202fda0b454b94c70c0136/specification/common/README.md?plain=1#L366-L375
[spec-env]: https://github.com/open-telemetry/opentelemetry-specification/blob/7394f2119f3bf3708b202fda0b454b94c70c0136/specification/configuration/sdk-environment-variables.md?plain=1#L204-L205
[spec-event]: https://github.com/open-telemetry/opentelemetry-specification/blob/7394f2119f3bf3708b202fda0b454b94c70c0136/specification/logs/data-model.md?plain=1#L445-L451
[loki-line]: https://github.com/grafana/loki/blob/9e3d262576e700b66a4e4c9147b68c81834c176c/pkg/validation/limits.go#L434-L435
[loki-otlp]: https://github.com/grafana/loki/blob/9e3d262576e700b66a4e4c9147b68c81834c176c/pkg/loghttp/push/otlp.go#L503
[loki-meta]: https://github.com/grafana/loki/blob/9e3d262576e700b66a4e4c9147b68c81834c176c/pkg/validation/limits.go#L605-L606
[gc-256]: https://grafana.com/docs/grafana-cloud/platform/security-and-account-management/account-management/cloud-stacks/grafana-dbcfg-app/logs/config-self-serve-api/#:~:text=By%20default%2C%20Grafana%20Cloud%20Logs%20drops%20all%20log%20lines
[grpc-4]: https://github.com/grpc/grpc-go/blob/dda86dbd9cecb8b35b58c73d507d81d67761205f/server.go#L60
[col-20]: https://github.com/open-telemetry/opentelemetry-collector/blob/9768c4adf52298e742fa509a7803f118facfde15/receiver/otlpreceiver/config.md?plain=1#L78
[os-session]: https://github.com/open-telemetry/opentelemetry-swift/blob/f299ff7cc949c4b19d4704d81e834685ec58bc2c/Sources/Instrumentation/Sessions/SessionLogRecordProcessor.swift#L24-L42
[rel-dd]: https://github.com/DataDog/dd-sdk-ios/tree/1d2a2917482c61928b81a753046de0de6531bdc9/DatadogSessionReplay
[rel-ddschema]: https://github.com/DataDog/rum-events-format/tree/3714d412ac7b4e890add3c94df2d32ea4e51eda1/schemas/session-replay/mobile
[rel-se]: https://github.com/getsentry/sentry-cocoa/tree/88c27122a67916d26ece8ae0cc4cab21c189e8e4/Sources/Swift/Integrations/SessionReplay
[rel-ph]: https://github.com/PostHog/posthog-ios/tree/d129c025b52c1d7eb0b25a1785aa96c17fa28956/PostHog/Replay
[rel-phdocs]: https://posthog.com/docs/session-replay/mobile#:~:text=Version%204.0%20removes%20wireframe%20mode
[rel-bd]: https://github.com/bitdriftlabs/capture-sdk/tree/903e57d4e2d25b34035346788734936765f6f882/platform/swift/source/replay
[rel-em]: https://github.com/embrace-io/embrace-apple-sdk/tree/6756dbeb03b44c7b2ba73d8867fe0b3e4bf3f67e
[rel-sp]: https://github.com/signalfx/splunk-otel-ios/tree/a77fa235402c800a37a38dfbf78e0ecec734bdb8
[rel-rr]: https://github.com/rrweb-io/rrweb/tree/15f2a02c452ad121570e6624d70e983bc21a6155
[rel-faro]: https://github.com/grafana/faro-web-sdk/tree/93b08ecd63292105c3433ae4e1591660ab7d36b6/packages/instrumentation-replay
[rel-cs]: https://github.com/open-telemetry/semantic-conventions-client-side/tree/623fc394ded94f5a27a68d67c43c75c8664c70c3
[rel-os]: https://github.com/open-telemetry/opentelemetry-swift/tree/f299ff7cc949c4b19d4704d81e834685ec58bc2c/Sources/Instrumentation/Sessions
