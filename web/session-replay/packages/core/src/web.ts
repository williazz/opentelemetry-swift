import type { Timeline, WebEvent, WebViewStream, Wireframe } from "./types.js";

/** rrweb event types this package reads. */
const META = 4;
const FULL_SNAPSHOT = 2;

/** A web view on screen whose page was recorded: its placeholder, where it sits in paint order, and its events. */
export interface WebViewLayer {
  /** The placeholder's index in the state's wireframes, in paint order. */
  index: number;
  wireframe: Wireframe;
  stream: WebViewStream;
  /** The content insets in force at the time asked, `[top, left, bottom, right]` in points. */
  insets: [top: number, left: number, bottom: number, right: number];
}

/** Returns the epoch milliseconds of a stream's first full snapshot, from which it can be shown, or `undefined`. */
export function webViewStartMs(stream: WebViewStream): number | undefined {
  const first = stream.events.findIndex((e) => e.type === META);
  if (first < 0) return undefined;
  return stream.events.slice(first).find((e) => e.type === FULL_SNAPSHOT)?.timestamp;
}

/**
 * Picks the web view placeholders in `wireframes` whose page was recorded and has a full snapshot by `timeMs`,
 * in paint order. A viewer draws the wireframes up to each one, then the page, then the rest.
 */
export function webViewLayers(timeline: Timeline, wireframes: readonly Wireframe[], timeMs: number): WebViewLayer[] {
  const streams = timeline.webViews;
  if (!streams?.size) return [];
  const layers: WebViewLayer[] = [];
  wireframes.forEach((wireframe, index) => {
    if (wireframe.k !== "p") return;
    const stream = streams.get(wireframe.id);
    if (!stream) return;
    const start = webViewStartMs(stream);
    if (start === undefined || start > timeMs) return;
    layers.push({ index, wireframe, stream, insets: webViewInsetsAt(stream, timeMs) });
  });
  return layers;
}

/** The insets a stream's web view had at `timeMs`: the latest reported at or before it, else the first. */
export function webViewInsetsAt(stream: WebViewStream, timeMs: number): [number, number, number, number] {
  let found = stream.insets[0];
  for (const entry of stream.insets) {
    if (entry[0] > timeMs) break;
    found = entry;
  }
  return found ? [found[1], found[2], found[3], found[4]] : [0, 0, 0, 0];
}

const CUSTOM = 5;
const SAFE_AREA_TAG = "otel.safe-area";
const SAFE_AREA_ENV = /env\(\s*safe-area-inset-(top|right|bottom|left)\s*(?:,(?:[^()]|\([^()]*\))*)?\)/g;

interface SafeArea {
  top: number;
  right: number;
  bottom: number;
  left: number;
}

/**
 * Returns `events` with each `env(safe-area-inset-*)` in their style text replaced by the page's safe area, which the
 * recorder reports as `otel.safe-area` custom events. A replayed page has no safe area, so without this, a page
 * padded by it draws too high. Each page, from one Meta event to the next, takes the last report sent while it was
 * shown: a page reads its safe area only after its snapshot, and may first read zeros before its layout settles. A
 * page that sent none keeps the last report of an earlier page.
 */
export function withSafeAreaInsets(events: readonly WebEvent[]): WebEvent[] {
  const pageAreas: (SafeArea | undefined)[] = [];
  let area: SafeArea | undefined;
  let page = -1;
  for (const event of events) {
    if (event.type === META || page < 0) pageAreas[++page] = area;
    area = safeAreaOf(event) ?? area;
    pageAreas[page] = safeAreaOf(event) ?? pageAreas[page];
  }
  page = -1;
  return events.map((event) => {
    if (event.type === META || page < 0) page++;
    const inset = pageAreas[page];
    if (!inset) return event;
    const json = JSON.stringify(event);
    if (!json.includes("safe-area-inset-")) return event;
    return JSON.parse(json.replace(SAFE_AREA_ENV, (_, side: keyof SafeArea) => `${inset[side]}px`)) as WebEvent;
  });
}

function safeAreaOf(event: WebEvent): SafeArea | undefined {
  if (event.type !== CUSTOM) return undefined;
  const data = event.data as { tag?: unknown; payload?: Partial<Record<keyof SafeArea, unknown>> } | undefined;
  if (data?.tag !== SAFE_AREA_TAG || !data.payload) return undefined;
  const side = (key: keyof SafeArea) => (typeof data.payload![key] === "number" ? (data.payload![key] as number) : 0);
  return { top: side("top"), right: side("right"), bottom: side("bottom"), left: side("left") };
}

const ANIMATE_TAG = "otel.animate";

/** One `element.animate()` call the page made, as the recorder reported it. */
export interface WebAnimation {
  /** The page's own count of the call. */
  number: number;
  /** The rrweb id of the animated element. */
  id: number;
  /** When the call was made, or the recorder found it running, in epoch milliseconds. */
  startMs: number;
  /** How far it had played at `startMs`, in milliseconds of its own time. */
  elapsedMs: number;
  /** When the page cancelled it, if it did. */
  cancelMs?: number;
  keyframes: Record<string, string | number | null>[];
  timing: { delay?: number; endDelay?: number; duration?: number | string; iterations?: number; iterationStart?: number;
    direction?: string; easing?: string; fill?: string };
  playbackRate: number;
}

/**
 * Returns the Web Animations the page started with `element.animate()`, from `otel.animate` custom events (one call
 * each, or a frame's calls in `a`), each
 * page (Meta to Meta) on its own: an animation never outlives the page that made it. The recorder reports again, with
 * how far each has played, every animation still running or filling after each full snapshot.
 */
export function webAnimations(events: readonly WebEvent[]): WebAnimation[] {
  const found: WebAnimation[] = [];
  let open = new Map<number, WebAnimation>();
  for (const event of events) {
    if (event.type === META) {
      for (const animation of open.values()) animation.cancelMs ??= event.timestamp;
      open = new Map();
      continue;
    }
    if (event.type !== CUSTOM) continue;
    const data = event.data as { tag?: unknown; payload?: Record<string, unknown> } | undefined;
    if (data?.tag !== ANIMATE_TAG || !data.payload) continue;
    const entries = Array.isArray(data.payload.a) ? (data.payload.a as Record<string, unknown>[]) : [data.payload];
    for (const payload of entries) {
      if (typeof payload?.n !== "number") continue;
      if (payload.c) {
        const animation = open.get(payload.n);
        if (animation) animation.cancelMs ??= event.timestamp;
        continue;
      }
      if (typeof payload.id !== "number" || !Array.isArray(payload.kf)) continue;
      const timing = { ...(payload.t as WebAnimation["timing"]) };
      if (timing.iterations === -1) timing.iterations = Infinity;
      const animation: WebAnimation = {
        number: payload.n,
        id: payload.id,
        startMs: event.timestamp,
        elapsedMs: typeof payload.s === "number" ? payload.s : 0,
        keyframes: payload.kf as WebAnimation["keyframes"],
        timing,
        playbackRate: typeof payload.r === "number" ? payload.r : 1,
      };
      open.set(animation.number, animation);
      found.push(animation);
    }
  }
  return found;
}

const ASSET_TAG = "otel.asset";
const HASH = /^[0-9a-f]{64}$/;
const EXTENSIONS: Record<string, string> = {
  "image/png": "png", "image/jpeg": "jpg", "image/gif": "gif", "image/webp": "webp", "image/svg+xml": "svg",
  "image/avif": "avif", "image/x-icon": "ico", "image/vnd.microsoft.icon": "ico", "image/bmp": "bmp",
};

/**
 * Returns `events` with each custom-scheme URL the recorder hashed, in `otel.asset` custom events (`{u, h, mt}`, or
 * `{o, a: [[path under o, h, mt]]}`), replaced by its
 * place in an asset store: `storeTemplate` with `{h}` replaced by the SHA-256 and the extension of its type, such as
 * `/assets/{h}` → `/assets/<h>.svg`. A replayed page can't load the app's own schemes, such as Kiwix's `zim://`.
 */
export function withStoredAssets(events: readonly WebEvent[], storeTemplate: string | undefined): WebEvent[] {
  if (!storeTemplate?.includes("{h}")) return [...events];
  const stored = new Map<string, string>();
  const store = (url: unknown, hash: unknown, type: unknown) => {
    if (typeof url !== "string" || typeof hash !== "string" || !HASH.test(hash) || /^https?:/i.test(url)) return;
    const extension = typeof type === "string" ? EXTENSIONS[type.toLowerCase()] : undefined;
    stored.set(url, storeTemplate.replace(/\{h\}(\.[a-z0-9]+)?/i, extension ? `${hash}.${extension}` : hash));
  };
  for (const event of events) {
    if (event.type !== CUSTOM) continue;
    const data = event.data as { tag?: unknown; payload?: { u?: unknown; h?: unknown; mt?: unknown; o?: unknown; a?: unknown } } | undefined;
    const asset = data?.tag === ASSET_TAG ? data.payload : undefined;
    if (!asset) continue;
    if (!Array.isArray(asset.a)) {
      store(asset.u, asset.h, asset.mt);
      continue;
    }
    const origin = typeof asset.o === "string" ? asset.o : "";
    for (const entry of asset.a as unknown[]) {
      if (Array.isArray(entry) && typeof entry[0] === "string") store(origin + entry[0], entry[1], entry[2]);
    }
  }
  if (!stored.size) return [...events];
  const urls = [...stored.keys()].sort((a, b) => b.length - a.length).map((u) => u.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
  const pattern = new RegExp(`(${urls.join("|")})(?=[\\s"'),\\\\]|$)`, "g");
  return events.map((event) => {
    if (event.type === CUSTOM) return event;
    const json = JSON.stringify(event);
    if (!pattern.test(json)) return event;
    pattern.lastIndex = 0;
    return JSON.parse(json.replace(pattern, (url) => stored.get(url)!)) as WebEvent;
  });
}
