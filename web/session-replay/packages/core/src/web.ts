import type { Timeline, WebViewStream, Wireframe } from "./types.js";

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
