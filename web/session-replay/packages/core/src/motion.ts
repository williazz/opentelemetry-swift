import type { Animator } from "./animation.js";
import { tweenWireframe, tweenWireframes } from "./tween.js";
import type { Frame, Timeline, Touch, Wireframe } from "./types.js";

/** UIScrollView's normal deceleration rate: the share of velocity kept per millisecond after lift-off. */
export const DECELERATION_RATE = 0.998;

/** How long after lift-off a drag can still drive a scroll. */
const DECELERATION_HORIZON_MS = 3000;
/** The fewest wireframes that must move together to count as a scroll container's content. */
const MIN_GROUP = 3;
/** The shortest window over which the release velocity is measured. */
const RELEASE_WINDOW_MS = 30;

/** Wireframes that translate together between two frames by (dx, dy) points, as scroll content does. */
export interface RigidGroup {
  ids: ReadonlySet<number>;
  dx: number;
  dy: number;
  /** Wireframes only in the later frame that enter with the group, and ones only in the earlier that leave with it. */
  entering: ReadonlySet<number>;
  leaving: ReadonlySet<number>;
}

const groupCache = new WeakMap<Frame, WeakMap<Frame, RigidGroup | null>>();

function bounds(rects: Wireframe["f"][]): [number, number, number, number] {
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  for (const [x, y, w, h] of rects) {
    x0 = Math.min(x0, x); y0 = Math.min(y0, y); x1 = Math.max(x1, x + w); y1 = Math.max(y1, y + h);
  }
  return [x0, y0, x1, y1];
}

/**
 * The largest set of at least three wireframes that keep their size and move by the same offset, to the
 * nearest point, from `from` to `to`, or `null` when nothing moves that way. Wireframes only in `to` whose
 * position before the move lies past the group's edge it enters from count as entering, and the reverse for
 * leaving ones.
 */
export function rigidGroup(from: Frame, to: Frame): RigidGroup | null {
  let byTo = groupCache.get(from);
  if (!byTo) groupCache.set(from, (byTo = new WeakMap()));
  const cached = byTo.get(to);
  if (cached !== undefined) return cached;
  const before = new Map(from.wireframes.map((w) => [w.id, w]));
  const buckets = new Map<string, { ids: number[]; dx: number; dy: number }>();
  for (const w of to.wireframes) {
    const a = before.get(w.id);
    if (!a || a.k !== w.k || Math.abs(a.f[2] - w.f[2]) > 0.5 || Math.abs(a.f[3] - w.f[3]) > 0.5) continue;
    const dx = w.f[0] - a.f[0];
    const dy = w.f[1] - a.f[1];
    if (Math.abs(dx) < 1 && Math.abs(dy) < 1) continue;
    const key = `${Math.round(dx)},${Math.round(dy)}`;
    const bucket = buckets.get(key);
    if (bucket) bucket.ids.push(w.id);
    else buckets.set(key, { ids: [w.id], dx, dy });
  }
  let best: { ids: number[]; dx: number; dy: number } | undefined;
  for (const bucket of buckets.values()) if (!best || bucket.ids.length > best.ids.length) best = bucket;
  if (!best || best.ids.length < MIN_GROUP) {
    byTo.set(to, null);
    return null;
  }
  const { dx, dy } = best;
  const ids = new Set(best.ids);
  const after = new Map(to.wireframes.map((w) => [w.id, w]));
  const [ax0, ay0, ax1, ay1] = bounds(best.ids.map((id) => before.get(id)!.f));
  const [bx0, by0, bx1, by1] = bounds(best.ids.map((id) => after.get(id)!.f));
  const vertical = Math.abs(dy) >= Math.abs(dx);
  const entering = new Set<number>();
  for (const w of to.wireframes) {
    if (before.has(w.id)) continue;
    const [x, y, width, height] = w.f;
    const [px, py] = [x - dx, y - dy];
    const inBand = vertical ? x >= bx0 - 1 && x + width <= bx1 + 1 : y >= by0 - 1 && y + height <= by1 + 1;
    const past = vertical ? (dy < 0 ? py >= ay1 - 1 : py + height <= ay0 + 1) : (dx < 0 ? px >= ax1 - 1 : px + width <= ax0 + 1);
    if (inBand && past) entering.add(w.id);
  }
  const leaving = new Set<number>();
  for (const w of from.wireframes) {
    if (after.has(w.id)) continue;
    const [x, y, width, height] = w.f;
    const [nx, ny] = [x + dx, y + dy];
    const inBand = vertical ? x >= ax0 - 1 && x + width <= ax1 + 1 : y >= ay0 - 1 && y + height <= ay1 + 1;
    const past = vertical ? (dy < 0 ? ny + height <= by0 + 1 : ny >= by1 - 1) : (dx < 0 ? nx + width <= bx0 + 1 : nx >= bx1 - 1);
    if (inBand && past) leaving.add(w.id);
  }
  const group = { ids, dx, dy, entering, leaving };
  byTo.set(to, group);
  return group;
}

/** A finger's path along one axis through one drag: its samples, then UIScrollView deceleration after lift-off. */
export interface DragPath {
  downMs: number;
  upMs: number;
  /** [timeMs, position] samples from touch-down to lift-off. */
  samples: [number, number][];
  /** Position change per millisecond at lift-off. */
  releaseVelocity: number;
}

/** Each drag in `touches`, from touch-down to lift-off, along the vertical axis or the horizontal one. */
export function dragPaths(touches: readonly Touch[], axis: "x" | "y"): DragPath[] {
  const out: DragPath[] = [];
  let current: [number, number][] | undefined;
  for (const t of touches) {
    const at = axis === "x" ? t.x : t.y;
    if (t.phase === 0) current = [[t.timeMs, at]];
    else if (current) {
      current.push([t.timeMs, at]);
      if (t.phase === 2) {
        const [upMs, upAt] = current[current.length - 1]!;
        let i = current.length - 2;
        while (i > 0 && upMs - current[i]![0] < RELEASE_WINDOW_MS) i--;
        const [t0, p0] = current[Math.max(0, i)]!;
        out.push({ downMs: current[0]![0], upMs, samples: current, releaseVelocity: upMs > t0 ? (upAt - p0) / (upMs - t0) : 0 });
        current = undefined;
      }
    }
  }
  return out;
}

/** Where the content a drag moves would be at `timeMs`: the finger until lift-off, then decelerating. */
export function dragPosition(path: DragPath, timeMs: number, rate = DECELERATION_RATE): number {
  const { samples } = path;
  if (timeMs <= samples[0]![0]) return samples[0]![1];
  const [upMs, upAt] = samples[samples.length - 1]!;
  if (timeMs >= upMs) {
    const dt = Math.min(timeMs - upMs, DECELERATION_HORIZON_MS);
    return upAt + (path.releaseVelocity * (Math.pow(rate, dt) - 1)) / Math.log(rate);
  }
  let i = 1;
  while (samples[i]![0] < timeMs) i++;
  const [t0, p0] = samples[i - 1]!;
  const [t1, p1] = samples[i]!;
  return t1 > t0 ? p0 + ((p1 - p0) * (timeMs - t0)) / (t1 - t0) : p1;
}

const pathCache = new WeakMap<Timeline, Record<"x" | "y", DragPath[]>>();

function pathsOf(timeline: Timeline, axis: "x" | "y"): DragPath[] {
  let paths = pathCache.get(timeline);
  if (!paths) pathCache.set(timeline, (paths = { x: dragPaths(timeline.touches, "x"), y: dragPaths(timeline.touches, "y") }));
  return paths[axis];
}

/**
 * How far content a drag moves has gone from `fromMs` to `timeMs`, as a share of its move from `fromMs` to
 * `toMs`, or `undefined` when no drag moves it by at least a point in the direction `delta` says.
 */
export function dragProgress(paths: readonly DragPath[], fromMs: number, toMs: number, timeMs: number, delta: number): number | undefined {
  for (const path of paths) {
    if (path.downMs >= toMs || path.upMs + DECELERATION_HORIZON_MS <= fromMs) continue;
    const start = dragPosition(path, fromMs);
    const travel = dragPosition(path, toMs) - start;
    if (Math.abs(travel) < 1 || Math.sign(travel) !== Math.sign(delta)) continue;
    return Math.min(1, Math.max(0, (dragPosition(path, timeMs) - start) / travel));
  }
  return undefined;
}

function shifted(w: Wireframe, dx: number, dy: number): Wireframe {
  const out: Wireframe = { ...w, f: [w.f[0] + dx, w.f[1] + dy, w.f[2], w.f[3]] };
  if (w.cl) out.cl = w.cl;
  return out;
}

/**
 * The animator for touch-driven scrolling. Between two frames, content that moves rigidly (a scroll
 * container's wireframes) follows the finger that drags it, from the `tch` touch samples, and after lift-off
 * decelerates as UIScrollView does from the release velocity, arriving at the next frame's offset on time.
 * Wireframes that enter or leave with the content slide in and out with it instead of fading. Content no drag
 * explains keeps the plain blend. Opt in by putting it before `declaredAnimator` in `animators`.
 */
export const touchScrollAnimator: Animator = (state, timeline) => {
  const current = timeline.frames[state.frameIndex];
  const next = timeline.frames[state.frameIndex + 1];
  if (!current || !next || state.timeMs <= current.timeMs || state.timeMs >= next.timeMs) return state;
  const group = rigidGroup(current, next);
  if (!group) return state;
  const vertical = Math.abs(group.dy) >= Math.abs(group.dx);
  const q = dragProgress(pathsOf(timeline, vertical ? "y" : "x"), current.timeMs, next.timeMs, state.timeMs, vertical ? group.dy : group.dx);
  if (q === undefined) return state;
  const before = new Map(current.wireframes.map((w) => [w.id, w]));
  const after = new Map(next.wireframes.map((w) => [w.id, w]));
  const back = 1 - q;
  const wireframes: Wireframe[] = [];
  for (const w of state.wireframes) {
    if (group.ids.has(w.id)) wireframes.push(tweenWireframe(before.get(w.id)!, after.get(w.id)!, q));
    else if (group.entering.has(w.id) && !before.has(w.id)) wireframes.push(shifted(after.get(w.id)!, -group.dx * back, -group.dy * back));
    else if (group.leaving.has(w.id) && !after.has(w.id)) wireframes.push(shifted(before.get(w.id)!, group.dx * q, group.dy * q));
    else wireframes.push(w);
  }
  return { ...state, wireframes };
};

/**
 * The natural frequency of the critically damped spring UIKit's navigation push and pop, and sheet
 * presentation, follow, in radians per second: about half the way in 120 ms and settled by 550 ms, as
 * measured on iOS 27 recordings.
 */
export const TRANSITION_SPRING_RATE = 12;
/** How long a change with nothing moving (a tab switch, a cross-dissolve) takes after the tap. */
export const SWAP_MS = 100;
/** How long after lift-off a swap starts. */
const SWAP_DELAY_MS = 30;
/** How long a tap's transition runs before it counts as settled. */
const TRANSITION_MS = 600;
/** The latest the frame after a tap may come and still be taken as its response. */
const MAX_RESPONSE_MS = 700;
/** The farthest a finger may move, and the longest it may stay down, for a touch to be a tap. */
const TAP_SLOP_PT = 10;
const TAP_MAX_MS = 500;
/** The least share of a transition a gap between frames must span for the model to re-time it. */
const MIN_SPAN = 0.02;

/** Lift-off times of the taps in `touches`: touches that end near where they began, soon after. */
export function tapTimes(touches: readonly Touch[]): number[] {
  const out: number[] = [];
  let down: Touch | undefined;
  for (const t of touches) {
    if (t.phase === 0) down = t;
    else if (t.phase === 2) {
      if (!down || (Math.hypot(t.x - down.x, t.y - down.y) <= TAP_SLOP_PT && t.timeMs - down.timeMs <= TAP_MAX_MS)) out.push(t.timeMs);
      down = undefined;
    }
  }
  return out;
}

/** Progress of a critically damped spring at natural frequency `rate` (rad/s), `ms` after it starts. */
export function criticalSpring(ms: number, rate = TRANSITION_SPRING_RATE): number {
  if (ms <= 0) return 0;
  const x = (rate * ms) / 1000;
  return 1 - (1 + x) * Math.exp(-x);
}

function swapProgress(ms: number): number {
  const u = Math.min(1, Math.max(0, (ms - SWAP_DELAY_MS) / SWAP_MS));
  return u * u * (3 - 2 * u);
}

const tapCache = new WeakMap<Timeline, number[]>();

/**
 * The animator for tap-driven transitions. When a tap comes before the next frame and that frame follows within
 * MAX_RESPONSE_MS, the blend between the frames is re-timed to the transition the tap started: held until
 * lift-off, then UIKit's spring when content moves together (a push, pop or sheet), or a quick swap when
 * it doesn't (a tab switch). Each captured frame still shows at its own time. Opt in by putting it before
 * `declaredAnimator` in `animators`.
 */
export const tapTransitionAnimator: Animator = (state, timeline) => {
  const current = timeline.frames[state.frameIndex];
  const next = timeline.frames[state.frameIndex + 1];
  if (!current || !next || state.timeMs <= current.timeMs || state.timeMs >= next.timeMs) return state;
  if (current.viewport.width !== next.viewport.width || current.viewport.height !== next.viewport.height) return state;
  let taps = tapCache.get(timeline);
  if (!taps) tapCache.set(timeline, (taps = tapTimes(timeline.touches)));
  let tap: number | undefined;
  for (const t of taps) if (t < next.timeMs && t > current.timeMs - TRANSITION_MS) tap = t;
  if (tap === undefined) return state;
  if (current.timeMs < tap && next.timeMs - tap > MAX_RESPONSE_MS) return state;
  const curve = rigidGroup(current, next) ? (ms: number) => criticalSpring(ms)  : swapProgress;
  const from = curve(current.timeMs - tap);
  const span = curve(next.timeMs - tap) - from;
  if (span < MIN_SPAN) return state;
  const q = Math.min(1, Math.max(0, (curve(state.timeMs - tap) - from) / span));
  return { ...state, wireframes: tweenWireframes(current, next, q) };
};

/** Motion models by name, each an animator to run before `declaredAnimator`, in this order. */
export const MOTION_MODELS: Readonly<Record<string, Animator>> = { scroll: touchScrollAnimator, transition: tapTransitionAnimator };
