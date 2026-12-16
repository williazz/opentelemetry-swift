import { lerpColor, shiftColor } from "./color.js";
import type { PlaybackState } from "./tween.js";
import type { Rect, Timeline, Wireframe } from "./types.js";

/**
 * Changes what a playback state draws, after tweening. Animators are how players run motion the SDK declares
 * instead of sampling, such as Core Animation animations, at the display's refresh rate.
 */
export type Animator = (state: PlaybackState, timeline: Timeline) => PlaybackState;

/** A cubic Bézier timing curve's control points, as `CAMediaTimingFunction(controlPoints:)` takes them. */
export type TimingFunction = [c1x: number, c1y: number, c2x: number, c2y: number];

/** `CASpringAnimation`'s parameters. */
export type Spring = [mass: number, stiffness: number, damping: number, initialVelocity: number];

/** The key paths declared animations may change. */
export const ANIMATION_KEY_PATHS = [
  "position",
  "bounds.size",
  "opacity",
  "transform.translation",
  "transform.scale",
  "transform.rotation",
  "backgroundColor",
  "cornerRadius",
] as const;

export type AnimationKeyPath = (typeof ANIMATION_KEY_PATHS)[number];

/**
 * A declared Core Animation animation, after `CABasicAnimation`, `CAKeyframeAnimation` and `CASpringAnimation`:
 * an item of the optional `an` list on snapshot and mutation bodies. Frames are presentation frames, so a
 * player applies the change of the animated value since the frame's `ts`, never the value itself.
 */
export interface DeclaredAnimation {
  /** The layer's first wireframe, in paint order. */
  id: number;
  /** The layer's last wireframe, its sublayers' included, in paint order; `id` alone when absent. */
  n?: number;
  /** Key path; an animation on any other key path is ignored. */
  kp: AnimationKeyPath;
  /** Begin time, epoch milliseconds on the app clock, the clock of the body's `ts`. */
  b: number;
  /** Duration of one cycle in milliseconds; for a spring, its settling duration. */
  d: number;
  from?: AnimationValue;
  to?: AnimationValue;
  /** Keyframe values; override `from` and `to`. */
  kf?: AnimationValue[];
  /** Keyframe times, 0 to 1, one per keyframe; evenly spaced when absent. */
  kt?: number[];
  /** Timing curve; linear when absent, as in Core Animation. */
  tf?: TimingFunction;
  /** Spring parameters; when present, the spring replaces `tf`. */
  sp?: Spring;
  /** Repeat count, as `repeatCount`; `-1` repeats forever. Default `1`. */
  rc?: number;
  /** Whether each cycle plays back in reverse, as `autoreverses`. */
  ar?: boolean;
  /** The anchor `transform.scale` and `transform.rotation` turn about, in screen points; the centre of `id`'s frame when absent. */
  o?: [x: number, y: number];
}

/**
 * A key path's value, in points: a number (`opacity`, `cornerRadius`, `transform.rotation` in radians,
 * a uniform `transform.scale`), a pair (`position`, `bounds.size`, `transform.translation`, a per-axis
 * `transform.scale`) or a hex colour (`backgroundColor`, `RRGGBB` or `RRGGBBAA`, with or without `#`).
 */
export type AnimationValue = number | string | [number, number];

/** Evaluates a cubic Bézier timing curve at `x`, as CSS and Core Animation do. */
export function cubicBezier([x1, y1, x2, y2]: readonly [number, number, number, number], x: number): number {
  if (x <= 0) return 0;
  if (x >= 1) return 1;
  const sample = (a: number, b: number, t: number) => ((1 - 3 * b + 3 * a) * t + (3 * b - 6 * a)) * t * t + 3 * a * t;
  let lo = 0;
  let hi = 1;
  let t = x;
  for (let i = 0; i < 24; i++) {
    const v = sample(x1, x2, t);
    if (Math.abs(v - x) < 1e-6) break;
    if (v < x) lo = t;
    else hi = t;
    t = (lo + hi) / 2;
  }
  return sample(y1, y2, t);
}

/**
 * Returns a spring's progress from `from` (0) to `to` (1) after `seconds`, solving the damped harmonic
 * oscillator `CASpringAnimation` models: `mass·x″ + damping·x′ + stiffness·x = 0`, where `x` is the distance
 * left to `to` as a fraction of the whole, starting at 1 with velocity `-initialVelocity`. Underdamped
 * springs overshoot past 1; critically damped and overdamped ones approach it without crossing.
 * Returns `undefined` for a mass or stiffness that isn't positive.
 */
export function springProgress([mass, stiffness, damping, initialVelocity]: readonly [number, number, number, number], seconds: number): number | undefined {
  if (!(mass > 0 && stiffness > 0 && damping >= 0)) return undefined;
  const w0 = Math.sqrt(stiffness / mass);
  const zeta = damping / (2 * Math.sqrt(stiffness * mass));
  const v0 = -(initialVelocity || 0);
  const t = Math.max(0, seconds);
  let x: number;
  if (zeta < 1) {
    const wd = w0 * Math.sqrt(1 - zeta * zeta);
    x = Math.exp(-zeta * w0 * t) * (Math.cos(wd * t) + ((zeta * w0 + v0) / wd) * Math.sin(wd * t));
  } else if (zeta === 1) {
    x = Math.exp(-w0 * t) * (1 + (v0 + w0) * t);
  } else {
    const root = w0 * Math.sqrt(zeta * zeta - 1);
    const r1 = -zeta * w0 + root;
    const r2 = -zeta * w0 - root;
    const c2 = (v0 - r1) / (r2 - r1);
    x = (1 - c2) * Math.exp(r1 * t) + c2 * Math.exp(r2 * t);
  }
  return 1 - x;
}

/** Returns when `animation` ends, in epoch milliseconds; `Infinity` when it repeats forever. */
export function animationEndMs(animation: DeclaredAnimation): number {
  const repeat = animation.rc === undefined ? 1 : animation.rc < 0 ? Infinity : animation.rc;
  return animation.b + animation.d * repeat * (animation.ar ? 2 : 1);
}

/**
 * Returns the progress of `animation` at `timeMs` from its first value (0) to its last (1), with `timeMs`
 * clamped to the animation's active span, or `undefined` for an animation without a positive duration.
 * A spring's progress passes 1 when it overshoots.
 */
export function animationProgress(animation: DeclaredAnimation, timeMs: number): number | undefined {
  if (!(animation.d > 0)) return undefined;
  const repeat = animation.rc === undefined ? 1 : animation.rc < 0 ? Infinity : animation.rc;
  const total = repeat * (animation.ar ? 2 : 1);
  if (!(total > 0)) return undefined;
  const cycles = Math.min(Math.max(0, (timeMs - animation.b) / animation.d), total);
  let cycle = Math.floor(cycles);
  let fraction = cycles - cycle;
  if (cycle >= total) {
    cycle = total - 1;
    fraction = 1;
  }
  const within = animation.ar && cycle % 2 === 1 ? 1 - fraction : fraction;
  if (animation.sp) return springProgress(animation.sp, (within * animation.d) / 1000);
  return animation.tf ? cubicBezier(animation.tf, within) : within;
}

const hex = (v: string) => (v.startsWith("#") ? v.slice(1) : v);

function mix(a: AnimationValue, b: AnimationValue, p: number): AnimationValue {
  if (typeof a === "number" && typeof b === "number") return a + (b - a) * p;
  if (Array.isArray(a) && Array.isArray(b)) return [a[0] + (b[0] - a[0]) * p, a[1] + (b[1] - a[1]) * p];
  if (typeof a === "string" && typeof b === "string") return lerpColor(hex(a), hex(b), Math.min(1, Math.max(0, p))) ?? hex(b);
  return p < 0.5 ? a : b;
}

/** Returns the animated value at progress `p`; progress past 0 or 1 extrapolates the nearest segment. */
export function animationValue(animation: DeclaredAnimation, p: number): AnimationValue | undefined {
  const frames = animation.kf ?? (animation.from !== undefined && animation.to !== undefined ? [animation.from, animation.to] : undefined);
  if (!frames?.length) return undefined;
  if (frames.length === 1) return frames[0];
  const times = animation.kt?.length === frames.length ? animation.kt : frames.map((_, i) => i / (frames.length - 1));
  let i = 0;
  while (i < times.length - 2 && p > times[i + 1]!) i++;
  const span = times[i + 1]! - times[i]!;
  return mix(frames[i]!, frames[i + 1]!, span > 0 ? (p - times[i]!) / span : 1);
}

/** Returns the value of `animation` at `timeMs`, clamped to its active span. */
export function animationValueAt(animation: DeclaredAnimation, timeMs: number): AnimationValue | undefined {
  const p = animationProgress(animation, timeMs);
  return p === undefined ? undefined : animationValue(animation, p);
}

const pairOf = (v: AnimationValue): [number, number] | undefined =>
  Array.isArray(v) ? v : typeof v === "number" ? [v, v] : undefined;

function within(inner: Rect, outer: Rect): boolean {
  const e = 0.5;
  return inner[0] >= outer[0] - e && inner[1] >= outer[1] - e && inner[0] + inner[2] <= outer[0] + outer[2] + e && inner[1] + inner[3] <= outer[1] + outer[3] + e;
}

function mapRect(r: Rect, map: (x: number, y: number) => [number, number]): Rect {
  const [x0, y0] = map(r[0], r[1]);
  const [x1, y1] = map(r[0] + r[2], r[1] + r[3]);
  return [Math.min(x0, x1), Math.min(y0, y1), Math.abs(x1 - x0), Math.abs(y1 - y0)];
}

/** Moves a wireframe's frame, and its clip when `moveClip`, by a point mapping. */
function mapWireframe(w: Wireframe, map: (x: number, y: number) => [number, number], moveClip: boolean): Wireframe {
  const out: Wireframe = { ...w, f: mapRect(w.f, map) };
  if (w.cl && moveClip) out.cl = mapRect(w.cl, map);
  return out;
}

/**
 * Applies the change of one key path from `before` (its value at the frame's `ts`) to `after` (its value now)
 * to a presentation-frame wireframe, returning a new wireframe; any other key path leaves it as is.
 * Position and translation shift the frame by the difference; opacity multiplies by the ratio; scale scales
 * by the ratio about `anchor`; rotation turns about `anchor`; size, colour and corner radius add the
 * difference. A clip inside `layer`, the frame of the animated layer at `ts`, belongs to the layer and moves
 * with it; any other clip stays.
 */
export function applyKeyPathDelta(
  w: Wireframe,
  keyPath: string,
  before: AnimationValue,
  after: AnimationValue,
  anchor: readonly [number, number],
  layer: Rect,
): Wireframe {
  const moveClip = !!w.cl && within(w.cl, layer);
  switch (keyPath) {
    case "position":
    case "transform.translation": {
      if (!Array.isArray(before) || !Array.isArray(after)) return w;
      const dx = after[0] - before[0];
      const dy = after[1] - before[1];
      return mapWireframe(w, (x, y) => [x + dx, y + dy], moveClip);
    }
    case "opacity": {
      if (typeof before !== "number" || typeof after !== "number") return w;
      const op = Math.abs(before) > 1e-6 ? (w.op ?? 1) * (after / before) : after;
      return { ...w, op: Math.min(1, Math.max(0, op)) };
    }
    case "transform.scale": {
      const a = pairOf(before);
      const b = pairOf(after);
      if (!a || !b || Math.abs(a[0]) < 1e-6 || Math.abs(a[1]) < 1e-6) return w;
      const rx = b[0] / a[0];
      const ry = b[1] / a[1];
      const [ox, oy] = anchor;
      const out = mapWireframe(w, (x, y) => [ox + (x - ox) * rx, oy + (y - oy) * ry], moveClip);
      const r = Math.min(Math.abs(rx), Math.abs(ry));
      if (w.cr !== undefined) out.cr = w.cr * r;
      if (w.bw !== undefined) out.bw = w.bw * r;
      if (w.t?.s !== undefined) out.t = { ...w.t, s: w.t.s * Math.abs(ry) };
      return out;
    }
    case "transform.rotation": {
      if (typeof before !== "number" || typeof after !== "number") return w;
      const turn = after - before;
      const [ox, oy] = anchor;
      const [x, y, width, height] = w.f;
      const cx = x + width / 2 - ox;
      const cy = y + height / 2 - oy;
      const nx = ox + cx * Math.cos(turn) - cy * Math.sin(turn);
      const ny = oy + cx * Math.sin(turn) + cy * Math.cos(turn);
      return { ...w, f: [nx - width / 2, ny - height / 2, width, height], rot: (w.rot ?? 0) + turn };
    }
    case "bounds.size": {
      if (!Array.isArray(before) || !Array.isArray(after)) return w;
      const [x, y, width, height] = w.f;
      const dw = after[0] - before[0];
      const dh = after[1] - before[1];
      return { ...w, f: [x - dw / 2, y - dh / 2, Math.max(0, width + dw), Math.max(0, height + dh)] };
    }
    case "backgroundColor": {
      if (typeof before !== "string" || typeof after !== "string") return w;
      const bg = shiftColor(w.bg, hex(before), hex(after));
      return bg === undefined ? w : { ...w, bg };
    }
    case "cornerRadius":
      return typeof before === "number" && typeof after === "number" ? { ...w, cr: Math.max(0, (w.cr ?? 0) + after - before) } : w;
    default:
      return w;
  }
}

/** Returns a scroll container's content offset at `timeMs`, interpolating linearly between its offsets. */
export function scrollOffsetAt(offsets: readonly (readonly [number, number, number])[], timeMs: number): [number, number] | undefined {
  if (!offsets.length) return undefined;
  let lo = 0;
  let hi = offsets.length - 1;
  if (timeMs <= offsets[0]![0]) return [offsets[0]![1], offsets[0]![2]];
  if (timeMs >= offsets[hi]![0]) return [offsets[hi]![1], offsets[hi]![2]];
  while (hi - lo > 1) {
    const mid = (lo + hi) >> 1;
    if (offsets[mid]![0] <= timeMs) lo = mid;
    else hi = mid;
  }
  const [t0, x0, y0] = offsets[lo]!;
  const [t1, x1, y1] = offsets[hi]!;
  const p = t1 > t0 ? (timeMs - t0) / (t1 - t0) : 1;
  return [x0 + (x1 - x0) * p, y0 + (y1 - y0) * p];
}

const TURNS: ReadonlySet<string> = new Set(["transform.scale", "transform.rotation"]);

/**
 * The animator for declared motion. Frames are presentation frames, so from the frame on screen it applies
 * what changed since that frame's `ts`: each declared animation's change to the wireframes `id` through `n`
 * (scale and rotation first, about their anchor at `ts`, then the rest), then each scroll container's
 * offset change, `(x at ts − x now, y at ts − y now)`, to its range, keeping each wireframe's own clip.
 * Wireframes it moves skip the blend toward the next frame, which already shows the motion.
 */
export const declaredAnimator: Animator = (state, timeline) => {
  const base = timeline.frames[state.frameIndex];
  const t = state.timeMs;
  if (!base || t <= base.timeMs) return state;
  const ts = base.timeMs;
  let order: Map<number, number> | undefined;
  const range = (first: number, last: number): [number, number] | undefined => {
    order ??= new Map(base.wireframes.map((w, i) => [w.id, i]));
    const i = order.get(first);
    const j = order.get(last);
    return i === undefined || j === undefined || j < i ? undefined : [i, j];
  };
  const moved = new Map<number, Wireframe>();
  const update = (i: number, change: (w: Wireframe) => Wireframe) => {
    const w = base.wireframes[i]!;
    moved.set(w.id, change(moved.get(w.id) ?? w));
  };
  for (const turns of [true, false]) {
    for (const animation of timeline.animations ?? []) {
      if (animation.b >= t) break;
      if (TURNS.has(animation.kp) !== turns || animationEndMs(animation) <= ts) continue;
      const before = animationValueAt(animation, ts);
      const after = animationValueAt(animation, t);
      if (before === undefined || after === undefined) continue;
      const span = range(animation.id, animation.n ?? animation.id);
      if (!span) continue;
      const layer = base.wireframes[span[0]]!.f;
      const anchor = animation.o ?? ([layer[0] + layer[2] / 2, layer[1] + layer[3] / 2] as const);
      for (let i = span[0]; i <= span[1]; i++) update(i, (w) => applyKeyPathDelta(w, animation.kp, before, after, anchor, layer));
    }
  }
  for (const scroll of base.scroll ?? []) {
    const now = scrollOffsetAt(timeline.scrollOffsets?.get(scroll.container) ?? [], t);
    if (!now) continue;
    const dx = scroll.x - now[0];
    const dy = scroll.y - now[1];
    const span = (dx || dy) && range(scroll.first, scroll.last);
    if (!span) continue;
    for (let i = span[0]; i <= span[1]; i++) update(i, (w) => mapWireframe(w, (x, y) => [x + dx, y + dy], false));
  }
  if (!moved.size) return state;
  return { ...state, wireframes: state.wireframes.map((w) => moved.get(w.id) ?? w) };
};
