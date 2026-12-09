import { frameIndexAt } from "./timeline.js";
import type { Frame, Rect, Timeline, Viewport, Wireframe } from "./types.js";
import { declaredAnimator, type Animator } from "./animation.js";
import { lerpColor } from "./color.js";
import { tweenMapCamera } from "./surfaces.js";

export { lerpColor };

export interface TweenOptions {
  /**
   * The longest a change animates, in milliseconds, ending at the frame that shows it. Frames closer
   * together than this are treated as samples of one continuous motion and interpolated linearly across
   * the whole gap; a change after a longer gap eases in over its last `maxTweenMs`. `0` steps from frame
   * to frame. Default `450`.
   */
  maxTweenMs?: number;
  /** Run after tweening, in order; default `[declaredAnimator]`. Pass `[]` to draw only captured frames. */
  animators?: readonly Animator[];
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
  if (a.mp && b.mp) out.mp = tweenMapCamera(a.mp, b.mp, p);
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
 * Whether a wireframe shows different content under the same id: another string or masked length for text,
 * another image for an image. The capture reuses ids when a view is recycled or a list's runs shift, so the
 * old and new content are different things and must not slide into each other.
 */
function contentChanged(a: Wireframe, b: Wireframe): boolean {
  if (a.k === "t") return a.t?.v !== b.t?.v || a.t?.m !== b.t?.m;
  if (a.k === "i") return a.im !== b.im;
  return false;
}

/**
 * Blends two frames' wireframes by id. Wireframes in both move; ones only in `to` fade in and ones only in
 * `from` fade out, keeping their place in paint order. A text or image wireframe whose content changed
 * crossfades in place: its old state fades out where it was while its new state fades in where it is.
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
      if (previous.k !== w.k) out.push(p < 0.5 ? previous : w);
      else if (contentChanged(previous, w)) out.push(fade(previous, 1 - p), fade(w, p));
      else out.push(tweenWireframe(previous, w, p));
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
  const state = tweenedStateAt(timeline, timeMs, options);
  if (!state) return null;
  return withoutPendingPlaceholders((options.animators ?? DEFAULT_ANIMATORS).reduce((s, animate) => animate(s, timeline), state), timeline);
}

/**
 * How long a newly shown `drawn` placeholder stays hidden. The SDK sends one for text it has not read yet,
 * and its read of a new page spans several walks, so its first bars are usually replaced by the text soon after.
 */
export const PENDING_PLACEHOLDER_MS = 1500;

function withoutPendingPlaceholders(state: PlaybackState, timeline: Timeline): PlaybackState {
  const firstSeen = timeline.firstSeenMs;
  if (!firstSeen) return state;
  const pending = (wf: Wireframe) =>
    wf.lb === "drawn" && wf.t !== undefined && wf.t.v === undefined && state.timeMs - (firstSeen.get(wf.id) ?? -Infinity) < PENDING_PLACEHOLDER_MS;
  return state.wireframes.some(pending) ? { ...state, wireframes: state.wireframes.filter((wf) => !pending(wf)) } : state;
}

const DEFAULT_ANIMATORS: readonly Animator[] = [declaredAnimator];

function tweenedStateAt(timeline: Timeline, timeMs: number, options: TweenOptions): PlaybackState | null {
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
