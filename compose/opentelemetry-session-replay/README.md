# opentelemetry-session-replay-compose

**Experimental**

**`opentelemetry-session-replay-compose`** records what a Compose Multiplatform app shows on iOS as wireframes for OpenTelemetry Swift's `SessionReplay`, so Compose screens replay as text, shapes and image boxes. Without it, Compose's view is one `CMPMetalLayer` (a `CALayer` that presents IOSurface drawables) that the UIKit walk can't see into, and replay shows only the window background.

```mermaid
flowchart LR
  S[Compose state applied]:::y -->|≥ 50 ms settle, ≥ minimumInterval, ≤ 2 % budget| W[Kotlin walk: LayoutNode tree]:::b
  W -->|ReplayCodec v1 bytes, NSNotification| B[SessionReplayCompose decodes, ReplayEmbeddedContent.update]:::b
  B -->|walk brought forward| U[UIKit walk splices content into the Compose view]:::b
  U --> R[mask, cull, diff, encode, export as session.replay.*]:::y
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
```

## Usage

Set up `SessionReplayInstrumentation` in Swift as for any iOS app, add the `SessionReplayCompose` product from the same package, and install its bridge once replay starts:

```swift
replay.start()
ComposeSessionReplay.install()
```

Wrap the root content of each `ComposeUIViewController`:

```kotlin
fun MainViewController(): UIViewController = ComposeUIViewController {
    SessionReplayCapture { App() }
}
```

Depend on the library from the iOS source set, here through a Gradle composite build of this directory at the same fork revision as the app's Swift package:

```kotlin
// settings.gradle.kts
includeBuild("third_party/opentelemetry-session-replay-compose")
// shared/build.gradle.kts, iosMain
implementation("io.opentelemetry.swift:opentelemetry-session-replay-compose:0.1.0")
```

## Functions

- `SessionReplayCapture(enabled = true, content)`
  - : Composes `content` and walks its layout tree after state changes. `enabled` is read once; when false, nothing is walked.
- `Modifier.sessionReplayPrivacy(mode)`
  - : Overrides privacy for an element and its subtree, as `UIView.sessionReplayPrivacy` does: `Mask`, `Unmask` or `Hide`. The nearest override wins; `Hide` draws one placeholder and reads nothing inside. It may tighten the host view's privacy, never loosen it.
- `ComposeSessionReplay.start(minimumInterval, maximumInterval, mainThreadBudget)`
  - : The scheduler `SessionReplayCapture` starts; defaults match `SessionReplayConfig`: 0.25 s, 0.8 s and 0.02. Its `stats` report walks, their main-thread microseconds with encoding and image drawing, the slowest walk and the last walk's wireframe count.

## Description

### Capture

Each walk visits the `LayoutNode` tree from the root in z order, which is paint order, and maps each modifier's coordinates to the root, so offsets, graphics-layer transforms, scroll positions and clips apply. Layer alpha (including `graphicsLayer {}` blocks) multiplies down the tree, and alpha 0 hides a subtree.

| Source | Wireframe |
| --- | --- |
| `Modifier.background` (colour or brush, gradients averaged) | shape: fill, corner radius from the shape's outline |
| `Modifier.border` | shape: border colour and width, corner radius |
| text semantics with a text layout (`BasicText`, `Text`) | text: value, size with font scale, colour (style or colour producer), weight, alignment, line limit, generic family |
| `EditableText` semantics (`BasicTextField`) | text with role `input`; `secure` with `Password` semantics |
| `Modifier.paint` (`Image`, `Icon`) | image labelled `fill` or `fit`, tinted by its colour filter; with `privacy.images = .content`, its pixels |
| `Role.Image` semantics without `Modifier.paint` (for example Coil's `AsyncImage`) | image box, never pixels |

Keys are the node's `semanticsId` shifted left 6 bits, plus a slot, so a wireframe keeps its identifier while its node stays attached. The native side namespaces them as `1 << 51 | hostId << 32 | key`.

The layout tree has no public API. `ReplayWalker.kt` reads Compose UI internals (`LayoutNode`, its children, its coordinators' alpha), and backgrounds are read through Compose's inspector values, which `Modifier.background` records only while `isDebugInspectorInfoEnabled` is set; `SessionReplayCapture` sets it before its content composes. A Compose update can break either.

### Scheduling and cost

A walk runs only after a Compose snapshot applied a state change, at least 50 ms later so the change is laid out and drawn, no sooner than `minimumInterval` after the last walk, and within a budget bucket that fills at `mainThreadBudget` seconds per second up to 100 ms. While no native replay walks the Compose view, walks slow to one per 2 s. Compose runs on the main thread on iOS, so walk time, encoding, image drawing and native decoding count in the records' main-thread micros (`st[1]`).

### Privacy

Images are placeholders by default. When the native configuration sets `privacy.images` to `.content`, the bridge tells Kotlin, which draws each new painter at most 96 pixels on its longest edge, at most 4 per walk, and posts its pixels once before the frame that names them. Masking happens natively, with the same rules and defaults as UIKit views: text is masked by default, inputs follow `privacy.text`, secure text is always masked. Unmasked text crosses to Swift inside the app's process only.

### Codec

Kotlin encodes ReplayCodec v1, byte for byte the Flutter plugin's `lib/src/codec.dart`; the bridge decodes it with a vendored copy of the Flutter plugin's `FlutterReplayDecoder.swift` until `SessionReplay` ships the decoder as `ReplayEmbeddedContent.update(encoded:images:screen:mainThreadMicros:)`.

### Limits

- `Canvas` and `drawBehind` drawing, shaders and blur aren't drawn.
- Popups and dialogs, which Compose places in their own scene layers, aren't walked.
- Rotated boxes are drawn as their bounding box; rounded clips as rectangles.
- One `ComposeUIViewController` per app is supported.

### Tests

`./gradlew jvmTest` runs the codec tests and the walker tests against desktop Compose; the Swift bridge's tests are `SessionReplayComposeTests` in the package.
