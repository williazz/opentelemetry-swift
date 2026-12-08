import type { WebViewLayer, WebViewStream } from "@otel-session-replay/core";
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
}

const META = 4;

interface View {
  stream: WebViewStream;
  box: HTMLDivElement;
  page: HTMLDivElement;
  replayer: Replayer | null;
  firstMs: number;
  appliedMs: number;
  width: number;
  height: number;
  playing: boolean | null;
  speed: number;
}

/**
 * Shows recorded web view pages over the viewer's canvas. Each page is an rrweb `Replayer` in a sandboxed iframe,
 * placed and clipped to its placeholder wireframe, scaled to it, and seeked to the viewer's clock on every draw,
 * so it never runs a clock of its own. Pages that leave the screen are hidden, and rebuilt only when needed.
 */
export class WebViewOverlay {
  readonly #host: HTMLElement;
  readonly #views = new Map<WebViewStream, View>();

  /** `host` is positioned over the canvas, with the canvas's size; the overlay adds one box per web view to it. */
  constructor(host: HTMLElement) {
    this.#host = host;
  }

  /** Places, seeks and shows the pages of `frame.layers`; hides every other page. */
  render(frame: WebViewOverlayFrame): void {
    const shown = new Set<View>();
    frame.layers.forEach((layer, order) => {
      const view = this.#view(layer.stream);
      shown.add(view);
      this.#place(view, layer, frame.scale);
      view.box.style.zIndex = String(frame.zIndex ? frame.zIndex(order) : 1);
      view.box.hidden = false;
      this.#seek(view, frame.timeMs);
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
    let view = this.#views.get(stream);
    if (view) return view;
    const box = document.createElement("div");
    box.setAttribute("part", "web-view");
    box.style.cssText = "position:absolute;overflow:hidden;pointer-events:none;contain:strict;";
    const page = document.createElement("div");
    page.style.cssText = "position:absolute;left:0;top:0;transform-origin:0 0;";
    box.append(page);
    this.#host.append(box);
    const first = stream.events.findIndex((e) => e.type === META);
    const events = first > 0 ? stream.events.slice(first) : stream.events;
    view = { stream, box, page, replayer: null, firstMs: events[0]?.timestamp ?? 0, appliedMs: NaN, width: 0, height: 0, playing: null, speed: 1 };
    if (events.length >= 2) {
      view.replayer = new Replayer(events as never[], {
        root: page,
        mouseTail: false,
        skipInactive: false,
        showWarning: false,
        showDebug: false,
        triggerFocus: false,
        pauseAnimation: true,
        UNSAFE_replayCanvas: false,
      });
      const replayer = view.replayer;
      replayer.iframe.style.border = "0";
      replayer.iframe.style.display = "block";
      for (const element of replayer.wrapper.querySelectorAll(".replayer-mouse, .replayer-mouse-tail")) {
        if (element instanceof HTMLElement) element.style.display = "none";
      }
      const resize = (size: { width: number; height: number }) => {
        view!.width = size.width;
        view!.height = size.height;
      };
      replayer.on("resize", (size) => resize(size as { width: number; height: number }));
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
    const pageScale = view.width ? (contentWidth / view.width) * scale : scale;
    view.page.style.transform = `translate(${(x - vx + left) * scale}px, ${(y - vy + top) * scale}px) scale(${pageScale})`;
    void bottom;
  }

  #seek(view: View, timeMs: number): void {
    if (!view.replayer || timeMs === view.appliedMs) return;
    view.appliedMs = timeMs;
    view.replayer.pause(Math.max(0, timeMs - view.firstMs));
    view.playing = null;
  }

  #animate(view: View, playing: boolean, speed: number): void {
    if (view.playing === playing && view.speed === speed) return;
    view.playing = playing;
    view.speed = speed;
    const doc = view.replayer?.iframe.contentDocument;
    if (!doc) return;
    doc.documentElement?.classList.toggle("rrweb-paused", !playing);
    for (const animation of doc.getAnimations?.() ?? []) animation.playbackRate = speed;
  }
}
