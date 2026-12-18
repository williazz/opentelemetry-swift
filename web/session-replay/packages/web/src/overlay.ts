import { webAnimations, withSafeAreaInsets, withStoredAssets, type WebAnimation, type WebEvent, type WebViewLayer, type WebViewStream } from "@otel-session-replay/core";
import { Replayer } from "@rrweb/replay";

/** What the viewer shows at one moment: the web views on screen and how it draws them. */
export interface WebViewOverlayFrame {
  /** The session time shown, in epoch milliseconds. */
  timeMs: number;
  /** CSS pixels per screen point. */
  scale: number;
  /** The web views on screen, in paint order. */
  layers: readonly WebViewLayer[];
  /** Whether playback is running, so CSS animations in the pages run, and at what rate. */
  playing: boolean;
  speed: number;
  /** The z-index of each layer's page; the viewer stacks its canvases between them. */
  zIndex?: (layer: number) => number;
  /**
   * Where to load the images a page loaded through the app's own URL schemes, by SHA-256: an asset store URL with
   * `{h}`, such as the element's `assets`. Without it, those images don't load.
   */
  assets?: string;
}

const FULL_SNAPSHOT = 2;
const META = 4;
const INCREMENTAL = 3;
const SCROLL = 3;
const LARGE_VH = "--otel-replay-large-vh";
/** Scroll samples further apart than this are a stop and a new start, not one movement to interpolate. */
const SCROLL_GAP_MS = 400;

/** One node's recorded scroll offsets, `[ms, x, y]` by time. */
type ScrollTrack = [ms: number, x: number, y: number][];

interface View {
  stream: WebViewStream;
  box: HTMLDivElement;
  page: HTMLDivElement;
  replayer: Replayer | null;
  firstMs: number;
  appliedMs: number;
  seeking: boolean;
  width: number;
  height: number;
  usesLargeViewport: boolean;
  cssStarts: Map<Animation, number>;
  scrolls: Map<number, ScrollTrack>;
  /** How far the document is pulled past its top, in CSS pixels, as when it bounces. */
  overscrollY: number;
  /** The page's own Web Animations, and the ones replayed for them. */
  animations: WebAnimation[];
  replayed: Map<WebAnimation, { node: Element; animation: Animation }>;
}

/**
 * Shows recorded web view pages over the viewer's canvas. Each page is an rrweb `Replayer` in a sandboxed iframe,
 * placed and clipped to its placeholder wireframe, scaled to it, and seeked to the viewer's clock on every draw,
 * so it never runs a clock of its own. Pages that leave the screen are hidden, and rebuilt only when needed.
 */
export class WebViewOverlay {
  readonly #host: HTMLElement;
  readonly #views = new Map<WebViewStream, View>();
  #assets: string | undefined;

  /** `host` is positioned over the canvas, with the canvas's size; the overlay adds one box per web view to it. */
  constructor(host: HTMLElement) {
    this.#host = host;
  }

  /** Places, seeks and shows the pages of `frame.layers`; hides every other page. */
  render(frame: WebViewOverlayFrame): void {
    if ((frame.assets ?? undefined) !== this.#assets) {
      this.clear();
      this.#assets = frame.assets ?? undefined;
    }
    const shown = new Set<View>();
    frame.layers.forEach((layer, order) => {
      const view = this.#view(layer.stream);
      shown.add(view);
      view.box.style.zIndex = String(frame.zIndex ? frame.zIndex(order) : 1);
      view.box.hidden = false;
      this.#seek(view, frame.timeMs);
      this.#place(view, layer, frame.scale);
      this.#animate(view, frame.playing, frame.speed);
    });
    for (const view of this.#views.values()) if (!shown.has(view)) view.box.hidden = true;
  }

  /** Removes every page. */
  clear(): void {
    for (const view of this.#views.values()) {
      view.replayer?.destroy();
      view.box.remove();
    }
    this.#views.clear();
  }

  #view(stream: WebViewStream): View {
    const existing = this.#views.get(stream);
    if (existing) return existing;
    const box = document.createElement("div");
    box.setAttribute("part", "web-view");
    box.style.cssText = "position:absolute;overflow:hidden;pointer-events:none;contain:strict;";
    const page = document.createElement("div");
    page.style.cssText = "position:absolute;left:0;top:0;transform-origin:0 0;";
    box.append(page);
    this.#host.append(box);
    const first = stream.events.findIndex((e) => e.type === META);
    const pageEvents = withSafeAreaInsets(first > 0 ? stream.events.slice(first) : stream.events);
    const inset = stream.insets.some(([, top, , bottom]) => top > 0 || bottom > 0);
    const sized = inset ? pageEvents.map(withLargeViewport) : pageEvents;
    const events = withStoredAssets(sized, this.#assets);
    const view: View = {
      stream,
      box,
      page,
      replayer: null,
      firstMs: events[0]?.timestamp ?? 0,
      appliedMs: NaN,
      seeking: false,
      width: 0,
      height: 0,
      usesLargeViewport: sized.some((event, i) => event !== pageEvents[i]),
      cssStarts: new Map(),
      scrolls: scrollTracks(events),
      overscrollY: 0,
      animations: webAnimations(events),
      replayed: new Map(),
    };
    if (events.length >= 2) {
      view.replayer = new Replayer(events as never[], {
        root: page,
        mouseTail: false,
        skipInactive: false,
        showWarning: false,
        showDebug: false,
        triggerFocus: false,
        pauseAnimation: false,
        useVirtualDom: false,
        UNSAFE_replayCanvas: false,
      });
      const replayer = view.replayer;
      replayer.iframe.style.border = "0";
      replayer.iframe.style.display = "block";
      for (const element of replayer.wrapper.querySelectorAll(".replayer-mouse, .replayer-mouse-tail")) {
        if (element instanceof HTMLElement) element.style.display = "none";
      }
      const resize = (size: { width: number; height: number }) => {
        view.width = size.width;
        view.height = size.height;
      };
      replayer.on("resize", (size) => {
        if (view.seeking || !view.width) resize(size as { width: number; height: number });
        else {
          replayer.iframe.width = String(view.width);
          replayer.iframe.height = String(view.height);
        }
      });
      replayer.on("event-cast", (event) => this.#trackCSS(view, event as WebEvent));
      const meta = events.find((e) => e.type === META)?.data as { width?: number; height?: number } | undefined;
      if (meta?.width && meta.height) resize({ width: meta.width, height: meta.height });
    }
    this.#views.set(stream, view);
    return view;
  }

  #place(view: View, layer: WebViewLayer, scale: number): void {
    const [x, y, w, h] = layer.wireframe.f;
    const [top, left, bottom, right] = layer.insets;
    const clip = layer.wireframe.cl ?? layer.wireframe.f;
    const vx = Math.max(x, clip[0]);
    const vy = Math.max(y, clip[1]);
    const vw = Math.max(0, Math.min(x + w, clip[0] + clip[2]) - vx);
    const vh = Math.max(0, Math.min(y + h, clip[1] + clip[3]) - vy);
    const box = view.box.style;
    box.left = `${vx * scale}px`;
    box.top = `${vy * scale}px`;
    box.width = `${vw * scale}px`;
    box.height = `${vh * scale}px`;
    box.opacity = String(layer.wireframe.op ?? 1);
    const contentWidth = Math.max(1, w - left - right);
    const pointsPerPixel = view.width ? contentWidth / view.width : 1;
    const pageScale = pointsPerPixel * scale;
    const root = view.usesLargeViewport && view.replayer?.iframe.contentDocument?.documentElement;
    if (root) {
      const missing = h - view.height * pointsPerPixel;
      const inset = missing > 0 && [top, bottom, top + bottom].some((n) => n > 0 && Math.abs(n - missing) <= pointsPerPixel);
      const unit = inset ? `${h / pointsPerPixel / 100}px` : "";
      if (root.style.getPropertyValue(LARGE_VH) !== unit) root.style.setProperty(LARGE_VH, unit);
    }
    const pullY = -view.overscrollY * (pageScale / scale);
    view.page.style.transform = `translate(${(x - vx + left) * scale}px, ${(y - vy + top + pullY) * scale}px) scale(${pageScale})`;
    view.box.style.background = view.replayer ? pageBackground(view.replayer.iframe.contentDocument) : "";
  }

  #seek(view: View, timeMs: number): void {
    if (!view.replayer || timeMs === view.appliedMs) return;
    view.appliedMs = timeMs;
    view.seeking = true;
    try {
      view.replayer.pause(Math.max(0, Math.floor(timeMs) + 1 - view.firstMs));
    } finally {
      view.seeking = false;
    }
    this.#scroll(view, timeMs);
    this.#replayAnimations(view, timeMs);
  }

  /**
   * Replays the page's own `element.animate()` calls, which rrweb doesn't record: each one running at `timeMs` is
   * started again on its element, paused, and set to the time it had played.
   */
  #replayAnimations(view: View, timeMs: number): void {
    if (!view.animations.length) return;
    const mirror = view.replayer!.getMirror();
    for (const recorded of view.animations) {
      const running = recorded.startMs <= timeMs && !(recorded.cancelMs !== undefined && recorded.cancelMs <= timeMs);
      const node = running ? (mirror.getNode(recorded.id) as Node | null) : null;
      const element = node?.nodeType === Node.ELEMENT_NODE ? (node as Element) : null;
      let replayed = view.replayed.get(recorded);
      if (replayed && replayed.node !== element) {
        replayed.animation.cancel();
        view.replayed.delete(recorded);
        replayed = undefined;
      }
      if (!element || typeof element.animate !== "function") continue;
      if (!replayed) {
        try {
          const animation = element.animate(recorded.keyframes as Keyframe[], recorded.timing as KeyframeAnimationOptions);
          animation.pause();
          replayed = { node: element, animation };
          view.replayed.set(recorded, replayed);
        } catch {
          continue;
        }
      }
      replayed.animation.currentTime = recorded.elapsedMs + (timeMs - recorded.startMs) * recorded.playbackRate;
    }
  }

  /**
   * Sets every recorded scroll offset itself. rrweb samples offsets every 100 ms and applies the latest, so a fling
   * plays as jumps; between two samples of one movement this sets the offset in between, and shows a pull past the
   * top, which a document can't scroll to, as the page moving down.
   */
  #scroll(view: View, timeMs: number): void {
    const replayer = view.replayer!;
    const mirror = replayer.getMirror();
    view.overscrollY = 0;
    for (const [id, track] of view.scrolls) {
      const offset = scrollAt(track, timeMs);
      if (!offset) continue;
      const node = mirror.getNode(id) as Node | null;
      if (!node) continue;
      const [x, y] = offset;
      if (node.nodeType === Node.DOCUMENT_NODE) {
        (node as Document).defaultView?.scrollTo({ left: x, top: Math.max(0, y), behavior: "instant" });
        if (y < 0) view.overscrollY = y;
      } else if (node.nodeType === Node.ELEMENT_NODE) {
        (node as Element).scrollTo({ left: x, top: y, behavior: "instant" });
      }
    }
  }

  #trackCSS(view: View, event: WebEvent): void {
    if (event.type === FULL_SNAPSHOT) view.cssStarts.clear();
    else if (event.type !== INCREMENTAL || (event.data as { source?: number })?.source === SCROLL) return;
    const doc = view.replayer?.iframe.contentDocument;
    if (!doc) return;
    for (const animation of doc.getAnimations?.() ?? []) {
      if (animation.timeline !== doc.timeline) continue;
      if (!("animationName" in animation || "transitionProperty" in animation)) continue;
      if (!view.cssStarts.has(animation)) view.cssStarts.set(animation, event.timestamp);
    }
  }

  #animate(view: View, playing: boolean, speed: number): void {
    for (const [animation, startMs] of view.cssStarts) {
      if (animation.playState === "idle") {
        view.cssStarts.delete(animation);
        continue;
      }
      if (animation.playState === "paused") continue;
      const rate = playing ? speed : 0;
      if (animation.playbackRate !== rate) animation.playbackRate = rate;
      animation.currentTime = view.appliedMs - startMs;
    }
  }
}

function withLargeViewport(event: WebEvent): WebEvent {
  if (event.type !== FULL_SNAPSHOT && event.type !== INCREMENTAL) return event;
  const json = JSON.stringify(event);
  if (!/\dl?vh\b/i.test(json)) return event;
  let changed = false;
  const sized = JSON.parse(json, function (key, value) {
    if (typeof value !== "string") return value;
    if (key !== "_cssText" && key !== "style" && key !== "rule" && !(key === "textContent" && this.isStyle)) return value;
    const css = value.replace(
      /"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|url\([^)]*\)|\/\*[\s\S]*?\*\/|@(?:media|supports|container)\b[^{]*|(?<![\w.-])(-?(?:\d*\.)?\d+)l?vh\b/gi,
      (token, amount) => amount === undefined ? token : `calc(${amount} * var(${LARGE_VH}, 1vh))`,
    );
    if (css !== value) changed = true;
    return css;
  }) as WebEvent;
  return changed ? sized : event;
}

function scrollTracks(events: readonly { type: number; timestamp: number; data?: unknown }[]): Map<number, ScrollTrack> {
  const tracks = new Map<number, ScrollTrack>();
  const push = (id: number, sample: [number, number, number]) => {
    let track = tracks.get(id);
    if (!track) tracks.set(id, (track = []));
    track.push(sample);
  };
  for (const event of events) {
    if (event.type === FULL_SNAPSHOT) {
      const data = event.data as { node?: { id?: number }; initialOffset?: { left?: number; top?: number } } | undefined;
      const id = data?.node?.id;
      if (typeof id === "number") push(id, [event.timestamp, data?.initialOffset?.left ?? 0, data?.initialOffset?.top ?? 0]);
      continue;
    }
    if (event.type !== INCREMENTAL) continue;
    const data = event.data as { source?: number; id?: number; x?: number; y?: number } | undefined;
    if (data?.source !== SCROLL || typeof data.id !== "number" || typeof data.x !== "number" || typeof data.y !== "number") continue;
    push(data.id, [event.timestamp, data.x, data.y]);
  }
  return tracks;
}

/**
 * The recorded offset at `timeMs`, interpolated when it falls inside one movement, or `undefined` before the first
 * sample. rrweb's own offset is not kept: seeking forward from an earlier pause can leave a document scrolled where
 * the recording never was.
 */
function scrollAt(track: ScrollTrack, timeMs: number): [number, number] | undefined {
  let lo = 0;
  let hi = track.length;
  while (lo < hi) {
    const mid = (lo + hi) >> 1;
    if (track[mid]![0] <= timeMs) lo = mid + 1;
    else hi = mid;
  }
  const before = track[lo - 1];
  const after = track[lo];
  if (!before) return undefined;
  if (!after || after[0] - before[0] > SCROLL_GAP_MS) return [before[1], before[2]];
  const p = (timeMs - before[0]) / (after[0] - before[0]);
  return [before[1] + (after[1] - before[1]) * p, before[2] + (after[2] - before[2]) * p];
}

/** The colour behind a page: its body's background, else its root's, else white, as WebKit paints it. */
function pageBackground(doc: Document | null): string {
  if (!doc?.defaultView) return "#fff";
  for (const element of [doc.body, doc.documentElement]) {
    if (!element) continue;
    const color = doc.defaultView.getComputedStyle(element).backgroundColor;
    if (color && color !== "transparent" && color !== "rgba(0, 0, 0, 0)") return color;
  }
  return "#fff";
}
