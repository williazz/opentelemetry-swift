import type { DeclaredAnimation } from "./animation.js";
import type {
  ClickRecord,
  Frame,
  MutationBody,
  ReplayRecord,
  ReplayResource,
  ScrollPosition,
  ScrollSampleTuple,
  ScrollTuple,
  Timeline,
  Touch,
  Viewport,
  ViewportTuple,
  WebRecord,
  WebViewStream,
  Wireframe,
} from "./types.js";

function viewportOf(vp: ViewportTuple): Viewport {
  return { width: vp[0], height: vp[1], scale: vp[2] };
}

/**
 * Applies a mutation body to a wireframe list and returns the new list, leaving the input unchanged.
 * Removals apply first, then additions in order (each after its `previousId`, or first when it is
 * `null`), then updates, where a `null` value deletes the key.
 */
export function applyMutation(wireframes: readonly Wireframe[], body: Pick<MutationBody, "add" | "rm" | "up">): Wireframe[] {
  const removed = new Set(body.rm ?? []);
  const result = removed.size ? wireframes.filter((w) => !removed.has(w.id)) : wireframes.slice();
  for (const [previousId, wf] of body.add ?? []) {
    const index = previousId == null ? -1 : result.findIndex((w) => w.id === previousId);
    result.splice(index + 1, 0, wf);
  }
  if (body.up?.length) {
    const position = new Map(result.map((w, i) => [w.id, i]));
    for (const update of body.up) {
      const index = position.get(update.id);
      if (index === undefined) continue;
      const merged: Record<string, unknown> = { ...result[index] };
      for (const [key, value] of Object.entries(update)) {
        if (value === null) delete merged[key];
        else merged[key] = value;
      }
      result[index] = merged as unknown as Wireframe;
    }
  }
  return result;
}

const finite = (values: readonly unknown[]): values is number[] => values.every((v) => typeof v === "number" && Number.isFinite(v));

function tuples<T extends number[]>(value: T | T[] | undefined, length: number): T[] {
  if (!Array.isArray(value)) return [];
  const list = (typeof value[0] === "number" ? [value] : value) as unknown[];
  return list.filter((t): t is T => Array.isArray(t) && t.length === length && finite(t));
}

function scrollPositions(sc: ScrollTuple | ScrollTuple[] | undefined): ScrollPosition[] {
  return tuples(sc, 5).map(([container, first, last, x, y]) => ({ container, first, last, x, y }));
}

function bySequenceThenTime(a: ReplayRecord, b: ReplayRecord): number {
  if (a.sequence !== undefined && b.sequence !== undefined && a.sequence !== b.sequence) return a.sequence - b.sequence;
  return a.timeMs - b.timeMs;
}

/**
 * Replays one session's records into the frames it showed, in order, with its touches and images.
 * Mutations before the first snapshot are dropped, since they have nothing to apply to.
 */
export function buildTimeline(records: Iterable<ReplayRecord>, sessionId?: string): Timeline {
  const all = [...records];
  const id = sessionId ?? all.find((r) => r.kind !== "resource")?.sessionId ?? all[0]?.sessionId ?? "";
  const own = all
    .filter((r): r is Exclude<ReplayRecord, ClickRecord | WebRecord> => r.sessionId === id && r.kind !== "click" && r.kind !== "web")
    .sort(bySequenceThenTime);
  const clicks = all.filter((r): r is ClickRecord => r.sessionId === id && r.kind === "click");
  const frames: Frame[] = [];
  const touches: Touch[] = [];
  const animations: DeclaredAnimation[] = [];
  const scrollOffsets = new Map<number, [number, number, number][]>();
  const addOffset = (container: number, ms: number, x: number, y: number) => {
    const list = scrollOffsets.get(container);
    if (list) list.push([ms, x, y]);
    else scrollOffsets.set(container, [[ms, x, y]]);
  };
  const resources = new Map<string, ReplayResource>();
  const gaps: [number, number][] = [];
  let state: Omit<Frame, "timeMs" | "kind" | "sequence"> | null = null;
  let lastSequence: number | undefined;
  for (const record of own) {
    if (record.sequence !== undefined) {
      if (lastSequence !== undefined && record.sequence > lastSequence + 1) gaps.push([lastSequence, record.sequence]);
      lastSequence = record.sequence;
    }
    if (record.kind === "resource") {
      const b = record.body;
      resources.set(b.id, { id: b.id, mimeType: b.mt, width: b.w, height: b.h, data: b.d });
      continue;
    }
    if (record.kind === "snapshot") {
      const b = record.body;
      const scroll = scrollPositions(b.sc);
      state = { viewport: viewportOf(b.vp), screen: record.screen ?? b.scr ?? null, wireframes: b.wf, ...(scroll.length ? { scroll } : {}) };
    } else {
      if (!state) continue;
      const b = record.body;
      state = {
        viewport: b.vp ? viewportOf(b.vp) : state.viewport,
        screen: record.screen ?? ("scr" in b ? (b.scr ?? null) : state.screen),
        wireframes: b.add || b.rm || b.up ? applyMutation(state.wireframes, b) : state.wireframes,
        ...(b.sc ? { scroll: scrollPositions(b.sc) } : state.scroll ? { scroll: state.scroll } : {}),
      };
      for (const [container, ms, x, y] of tuples<ScrollSampleTuple>(b.ss, 4)) addOffset(container, ms, x, y);
    }
    if (state.wireframes.some((wf) => wf.vd?.t !== undefined && wf.vd.at === undefined)) {
      state = { ...state, wireframes: state.wireframes.map((wf) => (wf.vd?.t !== undefined && wf.vd.at === undefined ? { ...wf, vd: { ...wf.vd, at: record.timeMs } } : wf)) };
    }
    for (const [timeMs, phase, x, y] of record.body.tch ?? []) touches.push({ timeMs, phase, x, y });
    if (record.body.an) animations.push(...record.body.an);
    for (const s of state.scroll ?? []) addOffset(s.container, record.timeMs, s.x, s.y);
    frames.push({ timeMs: record.timeMs, kind: record.kind, sequence: record.sequence, ...state });
  }
  frames.sort((a, b) => a.timeMs - b.timeMs);
  const firstSeenMs = new Map<number, number>();
  for (const f of frames) for (const wf of f.wireframes) if (!firstSeenMs.has(wf.id)) firstSeenMs.set(wf.id, f.timeMs);
  touches.push(...clickTouches(clicks, frames, touches));
  touches.sort((a, b) => a.timeMs - b.timeMs);
  animations.sort((a, b) => a.b - b.b);
  for (const list of scrollOffsets.values()) list.sort((a, b) => a[0] - b[0]);
  const startMs = frames.length ? frames[0]!.timeMs : 0;
  const lastTouch = touches.length ? touches[touches.length - 1]!.timeMs : -Infinity;
  const endMs = frames.length ? Math.max(frames[frames.length - 1]!.timeMs, lastTouch) : 0;
  const webViews = webViewStreams(all.filter((r): r is WebRecord => r.sessionId === id && r.kind === "web"));
  return {
    sessionId: id,
    startMs,
    endMs,
    frames,
    touches,
    resources,
    gaps,
    animations,
    scrollOffsets,
    firstSeenMs,
    ...(webViews.size ? { webViews } : {}),
  };
}

/**
 * Joins `session.replay.web` records into one event stream per web view. Records count in their own sequence, so
 * chunks join in sequence order; a chunk run broken by a lost record is dropped whole.
 */
function webViewStreams(records: WebRecord[]): Map<number, WebViewStream> {
  const streams = new Map<number, WebViewStream>();
  const pending = new Map<number, { parts: string[]; count: number; sequence: number | undefined }>();
  let lastSequence: number | undefined;
  const gaps: [number, number][] = [];
  for (const record of records.slice().sort(bySequenceThenTime)) {
    if (record.sequence !== undefined) {
      if (lastSequence !== undefined && record.sequence > lastSequence + 1) gaps.push([lastSequence, record.sequence]);
      lastSequence = record.sequence;
    }
    const b = record.body;
    if (typeof b.wv !== "number") continue;
    let stream = streams.get(b.wv);
    if (!stream) streams.set(b.wv, (stream = { id: b.wv, events: [], insets: [], gaps: [] }));
    if (Array.isArray(b.in) && b.in.length === 4) stream.insets.push([record.timeMs, b.in[0], b.in[1], b.in[2], b.in[3]]);
    let events: unknown = b.ev;
    if (b.ck) {
      const [index, count] = b.ck;
      const run = pending.get(b.wv);
      const follows = run && index === run.parts.length && count === run.count &&
        (record.sequence === undefined || run.sequence === undefined || record.sequence === run.sequence + 1);
      if (index === 0) pending.set(b.wv, { parts: [b.ep ?? ""], count, sequence: record.sequence });
      else if (follows) {
        run.parts.push(b.ep ?? "");
        run.sequence = record.sequence;
      } else {
        pending.delete(b.wv);
        continue;
      }
      const current = pending.get(b.wv)!;
      if (current.parts.length < count) continue;
      pending.delete(b.wv);
      try {
        events = JSON.parse(current.parts.join(""));
      } catch {
        continue;
      }
    }
    if (!Array.isArray(events)) continue;
    for (const event of events) {
      if (event && typeof event === "object" && typeof event.type === "number" && typeof event.timestamp === "number") stream.events.push(event);
    }
  }
  for (const stream of streams.values()) {
    stream.events.sort((a, b) => a.timestamp - b.timestamp);
    stream.insets.sort((a, b) => a[0] - b[0]);
    stream.gaps = gaps;
  }
  return streams;
}

const CLICK_MATCH_MS = 150;
const CLICK_MATCH_POINTS = 12;

/**
 * Turns click events into touch-up marks. Click coordinates are screen pixels, so they are divided by the
 * scale of the frame showing at the click. A click that a body touch sample already marks is skipped.
 */
function clickTouches(clicks: ClickRecord[], frames: Frame[], samples: Touch[]): Touch[] {
  const out: Touch[] = [];
  for (const click of clicks) {
    let frame: Frame | undefined;
    for (const f of frames) {
      if (f.timeMs > click.timeMs && frame) break;
      frame = f;
    }
    const scale = frame?.viewport.scale || 1;
    const x = click.body.x / scale;
    const y = click.body.y / scale;
    const marked = samples.some(
      (t) => Math.abs(t.timeMs - click.timeMs) <= CLICK_MATCH_MS && Math.hypot(t.x - x, t.y - y) <= CLICK_MATCH_POINTS,
    );
    if (!marked) out.push({ timeMs: click.timeMs, phase: 2, x, y });
  }
  return out;
}

/** Returns the index of the last frame captured at or before `timeMs`, or -1 before the first. */
export function frameIndexAt(timeline: Timeline, timeMs: number): number {
  const frames = timeline.frames;
  let lo = 0;
  let hi = frames.length - 1;
  let found = -1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (frames[mid]!.timeMs <= timeMs) {
      found = mid;
      lo = mid + 1;
    } else hi = mid - 1;
  }
  return found;
}

/** Returns the touches in the `windowMs` up to and including `timeMs`. */
export function touchesNear(timeline: Timeline, timeMs: number, windowMs: number): Touch[] {
  const out: Touch[] = [];
  for (const t of timeline.touches) {
    if (t.timeMs > timeMs) break;
    if (t.timeMs > timeMs - windowMs) out.push(t);
  }
  return out;
}
