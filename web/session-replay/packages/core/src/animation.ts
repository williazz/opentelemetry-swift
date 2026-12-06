import { lerpColor } from "./color.js";
import type { PlaybackState } from "./tween.js";
import type { Timeline, Wireframe } from "./types.js";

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
 * A declared animation on one wireframe, after Core Animation's `CABasicAnimation`, `CAKeyframeAnimation` and
 * `CASpringAnimation`: an item of the optional `an` list on snapshot and mutation bodies.
 */
export interface DeclaredAnimation {
  /** Wireframe id. */
  id: number;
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

/**
 * Returns the progress of `animation` at `timeMs` from its first value (0) to its last (1), or `undefined`
 * when it isn't running. A spring's progress passes 1 when it overshoots.
 */
export function animationProgress(animation: DeclaredAnimation, timeMs: number): number | undefined {
  if (!(animation.d > 0) || timeMs < animation.b) return undefined;
  const repeat = animation.rc === undefined ? 1 : animation.rc < 0 ? Infinity : animation.rc;
  const cycles = (timeMs - animation.b) / animation.d;
  const total = repeat * (animation.ar ? 2 : 1);
  if (cycles >= total) return undefined;
  const cycle = Math.floor(cycles);
  const within = animation.ar && cycle % 2 === 1 ? 1 - (cycles - cycle) : cycles - cycle;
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

/**
 * Applies one key path's value to a wireframe, returning a new wireframe; any other key path leaves it as is.
 * Transforms apply to the captured frame about its centre, Core Animation's default anchor point.
 */
export function applyKeyPath(w: Wireframe, keyPath: string, value: AnimationValue): Wireframe {
  const [x, y, width, height] = w.f;
  const pair = Array.isArray(value) ? value : typeof value === "number" ? ([value, value] as [number, number]) : undefined;
  switch (keyPath) {
    case "opacity":
      return typeof value === "number" ? { ...w, op: value } : w;
    case "backgroundColor":
      return typeof value === "string" ? { ...w, bg: hex(value) } : w;
    case "cornerRadius":
      return typeof value === "number" ? { ...w, cr: value } : w;
    case "position":
      return Array.isArray(value) ? { ...w, f: [value[0] - width / 2, value[1] - height / 2, width, height] } : w;
    case "bounds.size":
      return Array.isArray(value) ? { ...w, f: [x + (width - value[0]) / 2, y + (height - value[1]) / 2, value[0], value[1]] } : w;
    case "transform.translation":
      return Array.isArray(value) ? { ...w, f: [x + value[0], y + value[1], width, height] } : w;
    case "transform.scale":
      return pair ? { ...w, f: [x + (width * (1 - pair[0])) / 2, y + (height * (1 - pair[1])) / 2, width * pair[0], height * pair[1]] } : w;
    case "transform.rotation":
      return typeof value === "number" ? { ...w, rot: value } : w;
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
