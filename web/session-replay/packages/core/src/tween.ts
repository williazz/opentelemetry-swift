import { frameIndexAt } from "./timeline.js";
import type { Frame, Rect, Timeline, Viewport, Wireframe } from "./types.js";

export interface TweenOptions {
  /**
   * The longest a change animates, in milliseconds, ending at the frame that shows it. Frames closer
   * together than this are treated as samples of one continuous motion and interpolated linearly across
   * the whole gap; a change after a longer gap eases in over its last `maxTweenMs`. `0` steps from frame
   * to frame. Default `450`.
   */
  maxTweenMs?: number;
}

/** What to draw at one instant: a captured frame, or a blend of two. */
export interface PlaybackState {
  timeMs: number;
  /** The index of the last captured frame at or before `timeMs`, or 0 before the first. */
  frameIndex: number;
  /** How far the blend toward the next frame has gone, 0 to 1. */
  progress: number;
  viewport: Viewport;
  screen: string | null;
  wireframes: Wireframe[];
}

export const DEFAULT_MAX_TWEEN_MS = 450;

const byIdCache = new WeakMap<Frame, Map<number, Wireframe>>();

function byId(frame: Frame): Map<number, Wireframe> {
  let map = byIdCache.get(frame);
  if (!map) byIdCache.set(frame, (map = new Map(frame.wireframes.map((w) => [w.id, w]))));
  return map;
}

function lerp(a: number, b: number, p: number): number {
  return a + (b - a) * p;
}

function lerpRect(a: Rect, b: Rect, p: number): Rect {
  return [lerp(a[0], b[0], p), lerp(a[1], b[1], p), lerp(a[2], b[2], p), lerp(a[3], b[3], p)];
}

function rgba(hex: string): [number, number, number, number] | undefined {
  if (hex.length !== 6 && hex.length !== 8) return undefined;
  const n = parseInt(hex, 16);
  if (Number.isNaN(n)) return undefined;
  if (hex.length === 6) return [(n >>> 16) & 255, (n >>> 8) & 255, n & 255, 255];
  return [(n >>> 24) & 255, (n >>> 16) & 255, (n >>> 8) & 255, n & 255];
}

const hex2 = (v: number) => Math.round(Math.min(255, Math.max(0, v))).toString(16).padStart(2, "0");

/** Blends two colours given as `RRGGBB` or `RRGGBBAA` hex; a missing colour is the other one, transparent. */
export function lerpColor(a: string | undefined, b: string | undefined, p: number): string | undefined {
  if (a === b) return a;
  const ca = a ? rgba(a) : undefined;
  const cb = b ? rgba(b) : undefined;
  if (!ca && !cb) return p < 0.5 ? a : b;
  const from = ca ?? [cb![0], cb![1], cb![2], 0];
  const to = cb ?? [ca![0], ca![1], ca![2], 0];
  return hex2(lerp(from[0], to[0], p)) + hex2(lerp(from[1], to[1], p)) + hex2(lerp(from[2], to[2], p)) + hex2(lerp(from[3], to[3], p));
}

/** Blends one wireframe toward its next state; geometry, opacity and colours move, the rest switches halfway. */
export function tweenWireframe(a: Wireframe, b: Wireframe, p: number): Wireframe {
  if (p <= 0) return a;
  if (p >= 1) return b;
  const base = p < 0.5 ? a : b;
  const out: Wireframe = { ...base, f: lerpRect(a.f, b.f, p) };
  if (a.cl && b.cl) out.cl = lerpRect(a.cl, b.cl, p);
  const op = lerp(a.op ?? 1, b.op ?? 1, p);
  if (op < 1) out.op = op;
  else delete out.op;
  const bg = lerpColor(a.bg, b.bg, p);
  if (bg !== undefined) out.bg = bg;
  const bc = lerpColor(a.bc, b.bc, p);
  if (bc !== undefined) out.bc = bc;
  if (a.bw !== undefined || b.bw !== undefined) out.bw = lerp(a.bw ?? 0, b.bw ?? 0, p);
  if (a.cr !== undefined || b.cr !== undefined) out.cr = lerp(a.cr ?? 0, b.cr ?? 0, p);
  if (a.t && b.t && base.t) {
    const c = lerpColor(a.t.c, b.t.c, p);
    out.t = { ...base.t, s: lerp(a.t.s ?? 17, b.t.s ?? 17, p) };
    if (c !== undefined) out.t.c = c;
  }
  return out;
}

function fade(w: Wireframe, factor: number): Wireframe {
  return { ...w, op: (w.op ?? 1) * factor };
}

/**
 * Blends two frames' wireframes by id. Wireframes in both move; ones only in `to` fade in and ones only in
 * `from` fade out, keeping their place in paint order.
 */
export function tweenWireframes(from: Frame, to: Frame, p: number): Wireframe[] {
  if (p <= 0) return from.wireframes;
  if (p >= 1) return to.wireframes;
  const fromIds = byId(from);
  const toIds = byId(to);
  const removedAfter = new Map<number | null, Wireframe[]>();
  let anchor: number | null = null;
  for (const w of from.wireframes) {
    if (toIds.has(w.id)) anchor = w.id;
    else {
      const list = removedAfter.get(anchor);
      if (list) list.push(w);
      else removedAfter.set(anchor, [w]);
    }
  }
  const out: Wireframe[] = [];
  const pushRemoved = (key: number | null) => {
    for (const w of removedAfter.get(key) ?? []) out.push(fade(w, 1 - p));
  };
  pushRemoved(null);
  for (const w of to.wireframes) {
    const previous = fromIds.get(w.id);
    if (previous) {
      out.push(previous.k === w.k ? tweenWireframe(previous, w, p) : p < 0.5 ? previous : w);
      pushRemoved(w.id);
    } else out.push(fade(w, p));
  }
  return out;
}

function easeInOut(p: number): number {
  return p < 0.5 ? 4 * p * p * p : 1 - Math.pow(-2 * p + 2, 3) / 2;
}

function sameViewport(a: Viewport, b: Viewport): boolean {
  return a.width === b.width && a.height === b.height;
}

/** Returns what to draw at `timeMs`, blending toward the next frame as `options` says, or `null` with no frames. */
export function playbackStateAt(timeline: Timeline, timeMs: number, options: TweenOptions = {}): PlaybackState | null {
  const frames = timeline.frames;
  if (!frames.length) return null;
  const maxTween = options.maxTweenMs ?? DEFAULT_MAX_TWEEN_MS;
  const index = Math.max(0, frameIndexAt(timeline, timeMs));
  const current = frames[index]!;
  const next = frames[index + 1];
  const still = (): PlaybackState => ({
    timeMs,
    frameIndex: index,
    progress: 0,
    viewport: current.viewport,
    screen: current.screen,
    wireframes: current.wireframes,
  });
  if (!next || maxTween <= 0 || timeMs < current.timeMs) return still();
  const gap = next.timeMs - current.timeMs;
  if (gap <= 0) return still();
  const duration = Math.min(gap, maxTween);
  const start = next.timeMs - duration;
  if (timeMs <= start) return still();
  const linear = (timeMs - start) / duration;
  const progress = gap <= maxTween ? linear : easeInOut(linear);
  if (!sameViewport(current.viewport, next.viewport)) {
    const target = progress < 0.5 ? current : next;
    return { timeMs, frameIndex: index, progress, viewport: target.viewport, screen: target.screen, wireframes: target.wireframes };
  }
  return {
    timeMs,
    frameIndex: index,
    progress,
    viewport: current.viewport,
    screen: progress < 0.5 ? current.screen : next.screen,
    wireframes: tweenWireframes(current, next, progress),
  };
}
