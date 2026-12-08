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
