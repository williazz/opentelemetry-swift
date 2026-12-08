# @otel-session-replay/web

**Experimental**

**`@otel-session-replay/web`** plays the pages an iOS app recorded inside its web views, the `session.replay.web` records, over the replay viewer's canvas. Each page is a stock [`@rrweb/replay`](https://github.com/rrweb-io/rrweb/tree/ef26d1eefe2dc8a8def4cc29de861da2ecfa716f/packages/replay) 2.4.0 `Replayer`, seeked to the viewer's clock on every draw and placed, clipped and scaled to the web view's placeholder wireframe.

```mermaid
flowchart LR
  A["session.replay.web records<br/>rrweb events, keyed by wv"]:::step --> B["core: timeline.webViews<br/>chunks joined, per view"]:::step
  B --> C["webViewLayers(timeline, t)<br/>frame, clip, opacity, insets"]:::step
  C --> D["WebViewOverlay.render<br/>Replayer.pause(t − first)"]:::step
  D --> E["page between the canvas<br/>below and above it"]:::outside
  classDef step fill:#fff2cc,stroke:#000,color:#000
  classDef outside fill:#cfe2f3,stroke:#000,color:#000
```

`<otel-session-replay>` loads it on demand, from `otel-session-replay-web.js` beside the embed, only when a session has web records, so sessions without web views don't download rrweb.

## Constructor

- `new WebViewOverlay(host)`
  - : Creates an overlay that adds one box per web view to `host`, an element positioned over the canvas with the canvas's size.

## Methods

- `render(frame)`
  - : Shows the pages of `frame.layers` at `frame.timeMs` and hides every other page. `frame` is a `WebViewOverlayFrame`: `timeMs` (epoch ms), `scale` (CSS pixels per point), `layers` (from core's `webViewLayers`), `playing` and `speed` (CSS animations in the page run only while playing, at that rate), and `zIndex(order)`, the stacking of each page among the viewer's canvases.
- `clear()`
  - : Destroys every page.

## Description

### Clock

The overlay never runs rrweb's own timer. On every draw it calls `Replayer.pause(timeMs − firstMs)`, which applies every event up to that time, so the page can't drift from the wireframes: in a 60 fps playback of the HackerNewsDemo web lab (2,728 frames at 1×, 1,364 at 2×, headless Chromium), every frame with a page on screen took 16.7 ms at the 95th percentile and none took over 34 ms. The web lab's banner changes colour every 500 ms; on frames rendered from the recording, replay's colour changes landed a median of 44 ms after the recording's (12 changes, run `wvp04`), within the 33 ms frame step plus the recording's own timing error.

### What it adds to rrweb

- **Scroll.** rrweb samples a scroll offset every 100 ms and jumps to the latest. Between two samples of one movement, under 400 ms apart, the overlay sets the offset in between; a pull past the top, which a document can't scroll to, moves the page down instead, as iOS's bounce does.
- **Background.** The box behind the page takes the page's body or root background colour, as WebKit paints it under overscroll.
- **Chrome.** The iframe has no border and rrweb's mouse cursor is hidden.
- **Insets.** The page starts below the web view's top content inset and is scaled so its CSS width fills the web view's width between the side insets.

### Fork or not

This package uses `@rrweb/replay` 2.4.0 unmodified, as an npm dependency bundled into `otel-session-replay-web.js`, with every bundled package's license in [`embed/THIRD_PARTY_NOTICES.md`](../../embed/THIRD_PARTY_NOTICES.md). Everything the embedded view needs (clock, placement, scroll, background) sits outside rrweb, so there is no fork and no patch list. Fork rrweb as `williazz/rrweb` only when a fix has to change the replayer itself; keep its patches in a `PATCHES.md` there, one commit per patch.

### Limits

- Fonts are the browser's: a page set in `-apple-system` wraps and spaces lines as macOS or Linux does, not as iOS does.
- Images, fonts and style sheets the page loaded by URL are fetched again from those URLs at replay time, or missing when they need the app's cookies.
- Canvas, video frames, pinch zoom and cross-origin frames that loaded before capture started are not recorded.

## Specifications

| Part | Source |
| --- | --- |
| Events | [rrweb event types](https://github.com/rrweb-io/rrweb/blob/ef26d1eefe2dc8a8def4cc29de861da2ecfa716f/packages/types/src/index.ts), version 2.4.0 |
| `session.replay.web` | [SessionReplay README](../../../../Sources/Instrumentation/SessionReplay/README.md#events) |
