# Unity (not measured): what the walk sees, and a GPU-host fallback

**`eval/apps/unity`**, part of the replay-fidelity eval, records why Unity is classed **blind by
construction** without a measured run, and designs a fallback for GPU-drawn hosts. No Unity build
was made: Unity's sign-up rejects every agent mailbox domain ("This email domain is not allowed"),
and the Captain chose to skip the measurement rather than create an account. Every claim below is
from source: the iOS player that ships in GameCI's `unityci/editor:ubuntu-6000.6.12f1-ios-4.0.0`
image (`Editor/Data/PlaybackEngines/iOSSupport/Trampoline`, open source, and the closed
`UnityRuntime.framework`, read by disassembling its simulator objects), UnityCsReference
[`6000.6.9f1`](https://github.com/Unity-Technologies/UnityCsReference/tree/6000.6.9f1) (the nearest
public tag), and the app that would have been measured.

```mermaid
flowchart LR
  subgraph app[Unity app process]
    C["C# uGUI / UI Toolkit"]:::b -->|draws| M["UnityView<br/>CAMetalLayer"]:::y
    C -.->|"only if the app builds an AccessibilityHierarchy<br/>and VoiceOver runs (or ForceEnabled)"| A["NativeAccessibilityNode<br/>: UIAccessibilityElement"]:::y
    A -->|setAccessibilityElements:| M
  end
  W[UIKit walk]:::p -->|"layer is CAMetalLayer"| P["one 'metal' placeholder"]:::p
  W -.->|"(a) read accessibilityElements"| A
  W -.->|"(b) opt-in drawViewHierarchy ≤1 Hz"| M
  classDef y fill:#fff2cc,stroke:#000,color:#b45f06
  classDef b fill:#cfe2f3,stroke:#000,color:#b45f06
  classDef p fill:#f4cccc,stroke:#000,color:#b45f06
```

## App that would have been measured

[Learn with Antura](https://apps.apple.com/app/id6778106096) ("Antura and the Letters",
[id1210334699](https://apps.apple.com/app/id1210334699)), `vgwb/Antura` @
`bdd24f0d2b2cd462ae8184443ef1093049e86946`, code BSD-2-Clause, assets CC-BY-4.0, Unity
`6000.6.12f1` (`ProjectSettings/ProjectVersion.txt`), uGUI with TextMeshPro (`com.unity.ugui`
2.6.0). Its menu scenes hold about 30 `TextMeshProUGUI` and 100 `Button` components (`app_Home`
15/19, `app_PlayerCreation` 8/38, `app_AnturaSpace` 3/38, `app_Map` 3/6, `app_Bootstrap` 2/1), no
legacy `Text`. `Packages/manifest.json` lists `com.unity.modules.accessibility` 1.0.0, but no script
uses `UnityEngine.Accessibility` (`AccessibilityHierarchy`, `AssistiveSupport`), so it never builds a
hierarchy. 36,213 files are in Git LFS.

## What the walk sees

`UnityView` is a `UnityRenderingView` whose `layerClass` is replaced at start-up with
`CAMetalLayer` for Metal (`Classes/UI/UnityView.mm:282-301`: `UnityRenderingView_LayerClassMTL`
returns `NSClassFromString(@"CAMetalLayer")`, installed by `class_replaceMethod`). uGUI and UI
Toolkit make no `UIView`s: every control, glyph and image is a draw call into that layer's
drawable. The SDK's walk stops at any view whose layer is a `CAMetalLayer` and draws it as a grey
placeholder labelled `metal` (`UIKitCaptureSource.swift:343-347` at 6d1f1fa0, `opaqueLabel(for:)`,
used at `:257`). Only UIKit the app adds above `UnityView` (the system keyboard for
`TouchScreenKeyboard`, which is out of process anyway, or native plugins' views) is captured. So
for a Unity app the replay is one full-screen placeholder for the whole session: text recall 0,
screen agreement 0, placeholder share about 1.0. That is **blind** by every branch of the
preregistered rule (`thesis-frameworks.md`), which predicted it.

## Fallback (a): read Unity's accessibility elements

**What Unity provides.** Since 2023.2 ("Accessibility: Added: Screen reader support APIs for Android
and iOS", 2023.2.0f1 release notes), an app can publish an `AccessibilityHierarchy` of
`AccessibilityNode`s with labels, roles and frames. On iOS the closed `UnityRuntime.framework`
mirrors each node as a `NativeAccessibilityNode`, a `UIAccessibilityElement` subclass, and attaches
them with `setAccessibilityElements:` to `UnityGetGLView()` (`NativeAccessibilityNode_p5ec7.o`, e.g.
offsets `0x474`, `0x848`, `0x128c`).

**Why it is empty in practice.** Three gates, all on the app side:

1. The app must build a hierarchy. uGUI and TextMeshPro build none; Antura builds none.
2. Unity accepts one only while a screen reader runs. `AssistiveSupport.activeHierarchy`'s setter
   applies the value only `if (isScreenReaderEnabled || Application.isEditor)`
   (`Modules/Accessibility/Managed/AssistiveSupport.cs:190`), and `isScreenReaderEnabled` is
   `screenReaderStatusOverride switch { ForceEnabled => true, ForceDisabled => false, _ =>
   AccessibilityManager.IsScreenReaderEnabled() }` (`:217-222`), which on iOS is a tail call to
   `UIAccessibilityIsVoiceOverRunning` (`AccessibilityManager_p5ec7.o` `0x1e8`). Unity observes
   `UIAccessibilityVoiceOverStatusDidChangeNotification` (`0x70`) and drops the hierarchy and its
   native nodes when VoiceOver turns off. With VoiceOver off, which is nearly every session, there
   are no elements to read unless the app sets `screenReaderStatusOverride = ForceEnabled`, which
   tells the app's own code that a screen reader is on.
3. Frames are pushed, not pulled, and go stale. `AccessibilityNodeManager::SetFrame` divides the
   pixel rect by `[UIScreen mainScreen].nativeScale` and calls `setAccessibilityFrame:`
   (`AccessibilityNodeManager_p5ec7.o` `0x5d8-0x61c`); labels likewise call `setAccessibilityLabel:`
   (`0x204`). Frames change only when C# sets them, calls `RefreshNodeFrames()`, or a geometry change
   requests a refresh (`AccessibilityManager.bindings.cs:263-267`, `:449`), so a scrolling list or
   an animated menu keeps its old rects.

**Cost of one read, by construction.** `NativeAccessibilityNode` overrides only actions
(`accessibilityActivate`, `accessibilityIncrement`, `accessibilityDecrement`, `accessibilityScroll:`,
`accessibilityPerformEscape`) and container plumbing, not the label, frame or traits getters. A read
of `UnityView.accessibilityElements` returns a stored `NSArray`, and each element's label, frame
and traits are stored `UIAccessibilityElement` properties: a few `objc_msgSend`s per element, no
call into IL2CPP, no allocation, no lock (`AccessibilityManager::Lock` is taken only by managed
writers). It runs on the main thread, which is also Unity's player loop thread
(`UnityAppController+Rendering.mm:31`, the display link on the main run loop). For the 30 labels
and 100 buttons of Antura's menus that is about 130 elements × 3 properties; it was not measured
because no build exists. The walk's measured cost for a native SwiftUI app is 3 ms per walk
(BikeShareLive, this eval), so the read would be a small fraction of it, but that is an inference.

**Design, if built.** In `opaqueLabel(for:)`'s `metal` branch, when the view's
`accessibilityElements` is a non-empty array of `UIAccessibilityElement`s (read the stored array
only; never call `accessibilityElementCount()` or `accessibilityElements` on `WKWebView` or
arbitrary views, which build their trees lazily), emit the placeholder and then one wireframe per
element: rect from `accessibilityFrame` (screen points) converted into window coordinates, a `t`
text wireframe from `accessibilityLabel` under the session's text masking (masked by default), and
a button or image style from `accessibilityTraits`. Wire-additive: old viewers draw the same `s`,
`t` and `i` kinds. **Verdict:** feasible and cheap, but it only helps apps that already publish a
hierarchy and force the screen-reader override, so it covers almost no shipped Unity app. Not worth
building on its own.

## Fallback (b): opt-in low-rate snapshot of the Metal surface

**What is readable.** The backbuffer is readable by default: `MetalHelper.mm:84` sets
`layer.framebufferOnly = (surface->framebufferOnly != 0)` from Player Setting "Metal Write-Only
Backbuffer" (`metalFramebufferOnly`, `UnityView.mm:218`, `DisplayManager.mm:599`), whose default is
0 in both bundled project templates and in Antura (`ProjectSettings.asset:125`). The layer presents
asynchronously (`MetalHelper.mm:51-52`: `presentsWithTransaction = NO`, `drawsAsynchronously =
YES`), so a snapshot gets the last presented frame. `-[CALayer renderInContext:]` does not capture
`CAMetalLayer` content; `-[UIView drawViewHierarchyInRect:afterScreenUpdates:NO]` does (Unity itself
uses `snapshotViewAfterScreenUpdates:` for the app switcher, `UnityAppController+ViewHandling.mm:125-129`).

**Design.** A config switch, off by default (`capturesGPUSurfaces`, valid only with images
`content`), because pixels carry all on-screen text and masking cannot apply to them. For each view
the walk would placeholder as `metal` and that covers at least a quarter of the window, at most once
a second and only when the walk is already running, draw that view with
`drawViewHierarchyInRect:afterScreenUpdates:NO` into a bitmap at a reduced scale, skip it when a
64-bit perceptual hash equals the last one, else JPEG-encode it and send it through the existing
image resource path as an `i` wireframe over the placeholder's rect. Wire-additive: old viewers
draw an image wireframe they already know. With (a) available, mask label rects in the bitmap.

**Costs known from arithmetic, not measured.** A 440×956 pt surface is 420,640 px at 1x (1.7 MB
BGRA), 105,160 px at 0.5x (0.4 MB). The draw and the encode run on the main thread and are the
dominant cost; at 1 Hz the encode can move off the main thread, the draw cannot. Bandwidth is one
JPEG per changed second instead of the walk's wireframe deltas. Both main-thread cost per snapshot
and bytes per minute need a measured run on a Unity build before any SDK change, per its own
thesis at n ≥ 10.

## Related

- `Sources/Instrumentation/SessionReplay/docs/eval/thesis-frameworks.md` on `dev/session-replay-frameworks`
- `eval/apps/bikeshare/` on `dev/session-replay-eval-kmp`, the Kotlin Multiplatform arm
