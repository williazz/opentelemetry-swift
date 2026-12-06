import { lerpColor } from "./color.js";
import type { PlaybackState } from "./tween.js";
import type { Timeline, Wireframe } from "./types.js";

/**
 * Changes what a playback state draws, after tweening. Animators are how players run motion the SDK declares
 * instead of sampling, such as Core Animation animations, at the display's refresh rate.
 */
export type Animator = (state: PlaybackState, timeline: Timeline) => PlaybackState;

export type TimingFunction = "linear" | "easeIn" | "easeOut" | "easeInEaseOut" | "default" | [x1: number, y1: number, x2: number, y2: number];

/**
 * A declared animation on one wireframe, after Core Animation's `CABasicAnimation` and `CAKeyframeAnimation`.
 * Proposed wire shape (not yet emitted by the SDK): an `an` array on snapshot and mutation bodies, each item
 * `{id, kp, b, d, from?, to?, kf?, kt?, tf?, rc?, ar?}`.
 */
export interface DeclaredAnimation {
  /** Wireframe id. */
  id: number;
  /** Key path: `opacity`, `backgroundColor`, `cornerRadius`, `position`, `position.x`, `position.y`, `bounds.size`, `transform.translation.x`, `transform.translation.y`, `transform.scale`. */
  kp: string;
  /** Begin time, epoch milliseconds. */
  b: number;
  /** Duration of one cycle, milliseconds. */
  d: number;
  from?: AnimationValue;
  to?: AnimationValue;
  /** Keyframe values; overrides `from` and `to`. */
  kf?: AnimationValue[];
  /** Keyframe times, 0 to 1, one per keyframe; evenly spaced when absent. */
  kt?: number[];
  tf?: TimingFunction;
  /** Repeat count; `Infinity` is sent as `-1`. Default `1`. */
  rc?: number;
  /** Whether each cycle plays back in reverse. */
  ar?: boolean;
}

export type AnimationValue = number | string | [number, number];

const BEZIER: Record<string, [number, number, number, number]> = {
  linear: [0, 0, 1, 1],
  easeIn: [0.42, 0, 1, 1],
  easeOut: [0, 0, 0.58, 1],
  easeInEaseOut: [0.42, 0, 0.58, 1],
  default: [0.25, 0.1, 0.25, 1],
};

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

function timing(tf: TimingFunction | undefined, p: number): number {
  const curve = Array.isArray(tf) ? tf : BEZIER[tf ?? "default"] ?? BEZIER.default!;
  return cubicBezier(curve, p);
}

/** Returns the cycle progress of `animation` at `timeMs`, 0 to 1, or `undefined` when it isn't running. */
export function animationProgress(animation: DeclaredAnimation, timeMs: number): number | undefined {
  if (!(animation.d > 0) || timeMs < animation.b) return undefined;
  const repeat = animation.rc === undefined ? 1 : animation.rc < 0 ? Infinity : animation.rc;
  const cycles = (timeMs - animation.b) / animation.d;
  const total = repeat * (animation.ar ? 2 : 1);
  if (cycles >= total) return undefined;
  const cycle = Math.floor(cycles);
  const within = cycles - cycle;
  return timing(animation.tf, animation.ar && cycle % 2 === 1 ? 1 - within : within);
}

function mix(a: AnimationValue, b: AnimationValue, p: number): AnimationValue {
  if (typeof a === "number" && typeof b === "number") return a + (b - a) * p;
  if (Array.isArray(a) && Array.isArray(b)) return [a[0] + (b[0] - a[0]) * p, a[1] + (b[1] - a[1]) * p];
  if (typeof a === "string" && typeof b === "string") return lerpColor(a, b, p) ?? b;
  return p < 0.5 ? a : b;
}

/** Returns the animated value at cycle progress `p`. */
export function animationValue(animation: DeclaredAnimation, p: number): AnimationValue | undefined {
  const frames = animation.kf ?? (animation.from !== undefined && animation.to !== undefined ? [animation.from, animation.to] : undefined);
  if (!frames?.length) return undefined;
  if (frames.length === 1) return frames[0];
  const times = animation.kt?.length === frames.length ? animation.kt : frames.map((_, i) => i / (frames.length - 1));
  let i = 0;
  while (i < times.length - 2 && p > times[i + 1]!) i++;
  const span = times[i + 1]! - times[i]!;
  return mix(frames[i]!, frames[i + 1]!, span > 0 ? Math.min(1, Math.max(0, (p - times[i]!) / span)) : 1);
}

/** Applies one key path's value to a wireframe, returning a new wireframe. */
export function applyKeyPath(w: Wireframe, keyPath: string, value: AnimationValue): Wireframe {
  const [x, y, width, height] = w.f;
  const num = (v: AnimationValue) => (typeof v === "number" ? v : Array.isArray(v) ? v[0] : Number.NaN);
  switch (keyPath) {
    case "opacity":
      return { ...w, op: num(value) };
    case "backgroundColor":
      return typeof value === "string" ? { ...w, bg: value } : w;
    case "cornerRadius":
      return { ...w, cr: num(value) };
    case "position":
      return Array.isArray(value) ? { ...w, f: [value[0] - width / 2, value[1] - height / 2, width, height] } : w;
    case "position.x":
      return { ...w, f: [num(value) - width / 2, y, width, height] };
    case "position.y":
      return { ...w, f: [x, num(value) - height / 2, width, height] };
    case "bounds.size":
      return Array.isArray(value) ? { ...w, f: [x + (width - value[0]) / 2, y + (height - value[1]) / 2, value[0], value[1]] } : w;
    case "transform.translation.x":
      return { ...w, f: [x + num(value), y, width, height] };
    case "transform.translation.y":
      return { ...w, f: [x, y + num(value), width, height] };
    case "transform.scale": {
      const s = num(value);
      return { ...w, f: [x + (width * (1 - s)) / 2, y + (height * (1 - s)) / 2, width * s, height * s] };
    }
    default:
      return w;
  }
}

/**
 * The animator for declared animations: each running animation overrides its key path on its wireframe,
 * evaluated at the playback time, so motion runs at the display's refresh rate whatever the walk interval.
 */
export const declaredAnimator: Animator = (state, timeline) => {
  const animations = timeline.animations;
  if (!animations?.length) return state;
  let byId: Map<number, number> | undefined;
  let wireframes: Wireframe[] | undefined;
  for (const animation of animations) {
    if (animation.b > state.timeMs) break;
    const p = animationProgress(animation, state.timeMs);
    if (p === undefined) continue;
    const value = animationValue(animation, p);
    if (value === undefined) continue;
    byId ??= new Map(state.wireframes.map((w, i) => [w.id, i]));
    const index = byId.get(animation.id);
    if (index === undefined) continue;
    wireframes ??= state.wireframes.slice();
    wireframes[index] = applyKeyPath(wireframes[index]!, animation.kp, value);
  }
  return wireframes ? { ...state, wireframes } : state;
};
