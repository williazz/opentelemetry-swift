# opentelemetry_session_replay

**Experimental**

**`opentelemetry_session_replay`** records what a Flutter app shows as wireframes for OpenTelemetry Swift's `SessionReplay`, so Flutter screens replay as text, shapes and image boxes instead of one placeholder for the Flutter view's Metal layer. iOS only.

```mermaid
flowchart LR
  F[Flutter frame drawn]:::y -->|post-frame, ≥ minimumInterval, ≤ 2 % budget| W[Dart walk: element + render tree]:::b
  W -->|binary message| P[plugin decodes, ReplayEmbeddedContent.update]:::b
  P -->|walk brought forward| U[UIKit walk splices content in place of the Metal placeholder]:::b
  U --> R[mask, cull, diff, encode, export as session.replay.*]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Usage

Set up `SessionReplayInstrumentation` in the app's native code as for any iOS app, then start the Dart side once, after `runApp`:

```dart
void main() {
  runApp(const MyApp());
  SessionReplay.start();
}
```

Add the package from the fork, with the app's own `opentelemetry-swift` package reference at the revision `ios/opentelemetry_session_replay/Package.swift` names:

```yaml
dependencies:
  opentelemetry_session_replay:
    git:
      url: https://github.com/williazz/opentelemetry-swift.git
      ref: <commit>
      path: flutter/opentelemetry_session_replay
```

The plugin needs Swift Package Manager integration (`flutter config --enable-swift-package-manager`).

## Static methods

- `SessionReplay.start({minimumInterval, maximumInterval, mainThreadBudget})`
  - : Starts capturing and returns the instance; later calls return it unchanged. Defaults match `SessionReplayConfig`: 250 ms, 800 ms and 0.02. It needs an initialized binding and never installs one, so an app's custom binding, such as a test-driver binding, keeps working.

## Instance properties

- `SessionReplay.stats` Read only
  - : A `ReplayWalkStats`: walks, their UI-isolate microseconds with encoding, the slowest walk and the last walk's wireframe count.

## Instance methods

- `SessionReplay.stop()`
  - : Stops walking. The native side keeps the last content until its own replay stops.

## Widgets

- `ReplayPrivacy(mode:, child:)`
  - : Overrides privacy for a subtree, as `UIView.sessionReplayPrivacy` does: `mask`, `unmask` or `hide`. The nearest override wins; `hide` draws one placeholder and reads nothing inside.

## Description

### Capture

Each walk visits the element tree from the root in child order, which is paint order, and takes geometry from render objects. A render object's transform, approximate clip and opacity compose with its render parent's, so transforms, scroll clips and fades apply. A child its parent doesn't paint hides its subtree: an offstage route, a hidden `IndexedStack` child, `Offstage`, or an opacity of 0.

| Source | Wireframe |
| --- | --- |
| `ColoredBox`, `BoxDecoration`, `ShapeDecoration`, `Material` (physical model and shape) | shape: fill (gradients averaged), uniform border, corner radius |
| `RenderParagraph` (`Text`, `RichText`) | text: value, size with text scale and transform, colour, weight, alignment, line limit, generic family |
| `RenderEditable` (`TextField`) | text with role `input`; `secure` when obscured or autofill-hinted as a password, one-time code or card field |
| `Icon` | image labelled `icon`, tinted |
| `RenderImage` (`Image`, `RawImage`) | image labelled `fill` or `fit`; with `privacy.images = .content`, its pixels |
| `DecorationImage` | image box labelled `fill` or `fit`, never pixels |

Keys come from an `Expando` per element, so a wireframe keeps its identifier while its element stays mounted. The native side namespaces them as `1 << 51 | hostId << 32 | key`.

### Scheduling and cost

A walk runs only after Flutter drew a frame since the last one, no sooner than `minimumInterval`, and within a budget bucket that fills at `mainThreadBudget` seconds per second up to 100 ms. It runs in a post-frame callback or between frames, never during build, layout or paint. While no native replay walks the Flutter view, for example before `SessionReplayInstrumentation.start()` or with replay off, walks slow to one per 2 s. Since Flutter 3.29, the UI isolate runs on the iOS main thread, so walk time, encoding and native decoding count in the records' main-thread micros (`st[1]`).

### Privacy

Images are placeholders by default. When the native configuration sets `privacy.images` to `.content`, the plugin tells the Dart side, which downscales each new image to 96 points on its longest edge, at most 4 per walk, reads back its pixels off the UI isolate, and sends them once; the native side encodes them as `session.replay.resource` records as it does `UIImageView` images.

Masking happens natively, with the same rules and defaults as UIKit views: text is masked by default, inputs follow `privacy.text`, secure text is always masked, and images are placeholders. Overrides on the Flutter view or its ancestors (`.hide`, `.mask`) win over everything inside. Unmasked text crosses the platform channel inside the app's process only.

### Limits

- `CustomPaint`, shaders, `BackdropFilter` and platform-view content aren't drawn; platform views draw through the native walk.
- Rotated boxes are drawn as their bounding box; rounded clips as rectangles.
- Touches on a `ReplayPrivacy(mode: hide)` subtree aren't dropped, unlike touches on hidden UIKit views.
- One implicit view is captured; add-to-app with several engines or views is untested.
