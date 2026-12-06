import { describe, expect, it } from "vitest";
import { animationProgress, animationValue, applyKeyPath, cubicBezier, springProgress, type DeclaredAnimation, type Spring } from "../src/animation.js";
import { buildTimeline } from "../src/timeline.js";
import { playbackStateAt } from "../src/tween.js";
import type { ReplayRecord, Wireframe } from "../src/types.js";

const rounded = (v: number | undefined) => (v === undefined ? v : Math.round(v * 1000) / 1000);

describe("declared animations", () => {
  it("evaluates timing curves like CSS", () => {
    expect(cubicBezier([0, 0, 1, 1], 0.3)).toBeCloseTo(0.3);
    expect(cubicBezier([0.42, 0, 0.58, 1], 0.5)).toBeCloseTo(0.5);
    expect(cubicBezier([0.42, 0, 1, 1], 0.5)).toBeLessThan(0.5);
  });

  it("paces linearly without a timing curve and follows tf when given", () => {
    const a: DeclaredAnimation = { id: 1, kp: "opacity", b: 0, d: 100, from: 0, to: 1 };
    expect(animationProgress(a, 25)).toBeCloseTo(0.25);
    expect(animationProgress({ ...a, tf: [0.42, 0, 1, 1] }, 25)).toBeCloseTo(cubicBezier([0.42, 0, 1, 1], 0.25));
  });

  it("runs repeats and autoreverse, then stops", () => {
    const a: DeclaredAnimation = { id: 1, kp: "opacity", b: 1000, d: 100, from: 0, to: 1, rc: 2, ar: true };
    expect([999, 1025, 1125, 1225, 1400].map((t) => rounded(animationProgress(a, t)))).toEqual([undefined, 0.25, 0.75, 0.25, undefined]);
  });

  it("interpolates keyframes at their key times", () => {
    const a: DeclaredAnimation = { id: 1, kp: "position", b: 0, d: 1, kf: [[0, 0], [10, 0], [10, 20]], kt: [0, 0.5, 1] };
    expect(animationValue(a, 0.25)).toEqual([5, 0]);
    expect(animationValue(a, 0.75)).toEqual([10, 10]);
  });

  it("blends hex colours with or without a leading #", () => {
    const a: DeclaredAnimation = { id: 1, kp: "backgroundColor", b: 0, d: 1, from: "#ff0000", to: "0000ff" };
    expect(animationValue(a, 0.5)).toBe("800080ff");
  });
});

describe("springs", () => {
  const underdamped: Spring = [1, 100, 10, 0];

  it("solves the damped oscillator CASpringAnimation models", () => {
    for (const sp of [underdamped, [1, 100, 20, 0], [2, 50, 40, 3], [1, 300, 15, -2]] as Spring[]) {
      const [m, k, c, v] = sp;
      const x = (t: number) => 1 - springProgress(sp, t)!;
      const h = 1e-4;
      expect(x(0)).toBeCloseTo(1, 9);
      expect((x(1e-7) - x(0)) / 1e-7).toBeCloseTo(-v, 3);
      for (const t of [0.05, 0.2, 0.7]) {
        const dx = (x(t + h) - x(t - h)) / (2 * h);
        const ddx = (x(t + h) - 2 * x(t) + x(t - h)) / (h * h);
        expect(m * ddx + c * dx + k * x(t)).toBeCloseTo(0, 2);
      }
    }
  });

  it("matches the closed form for an underdamped spring", () => {
    const wd = Math.sqrt(75);
    expect(springProgress(underdamped, 0.2)).toBeCloseTo(1 - Math.exp(-1) * (Math.cos(wd * 0.2) + (5 / wd) * Math.sin(wd * 0.2)), 12);
  });

  it("overshoots only when underdamped, and settles at 1", () => {
    const peak = (sp: Spring) => Math.max(...Array.from({ length: 200 }, (_, i) => springProgress(sp, i / 100)!));
    expect(peak(underdamped)).toBeGreaterThan(1.1);
    expect(peak([1, 100, 20, 0])).toBeLessThanOrEqual(1);
    expect(peak([1, 100, 40, 0])).toBeLessThanOrEqual(1);
    expect(springProgress(underdamped, 2)).toBeCloseTo(1, 3);
  });

  it("replaces tf and runs for the settling duration", () => {
    const a: DeclaredAnimation = { id: 1, kp: "transform.scale", b: 1000, d: 1500, from: 0.5, to: 1, sp: underdamped, tf: [0, 0, 1, 1] };
    expect(animationProgress(a, 1200)).toBeCloseTo(springProgress(underdamped, 0.2)!, 12);
    expect(animationProgress(a, 2500)).toBeUndefined();
    expect(animationValue(a, springProgress(underdamped, 0.3)!) as number).toBeGreaterThan(1);
  });

  it("rejects a spring without positive mass and stiffness", () => {
    expect(springProgress([0, 100, 10, 0], 0.1)).toBeUndefined();
    expect(animationProgress({ id: 1, kp: "opacity", b: 0, d: 100, from: 0, to: 1, sp: [1, 0, 1, 0] }, 50)).toBeUndefined();
  });
});

describe("key paths", () => {
  const w: Wireframe = { id: 1, k: "s", f: [10, 20, 40, 60] };

  it.each([
    ["position", [100, 100], { f: [80, 70, 40, 60] }],
    ["bounds.size", [20, 30], { f: [20, 35, 20, 30] }],
    ["opacity", 0.25, { op: 0.25 }],
    ["transform.translation", [5, -5], { f: [15, 15, 40, 60] }],
    ["transform.scale", 2, { f: [-10, -10, 80, 120] }],
    ["transform.scale", [0.5, 1], { f: [20, 20, 20, 60] }],
    ["transform.rotation", Math.PI / 2, { rot: Math.PI / 2 }],
    ["backgroundColor", "#336699", { bg: "336699" }],
    ["cornerRadius", 8, { cr: 8 }],
  ] as const)("applies %s", (kp, value, expected) => {
    expect(applyKeyPath(w, kp, value as never)).toEqual({ ...w, ...expected });
  });

  it("ignores key paths outside the whitelist", () => {
    for (const kp of ["position.x", "transform.translation.x", "bounds", "zPosition"]) expect(applyKeyPath(w, kp, 5)).toBe(w);
  });
});

describe("declaredAnimator", () => {
  it("overrides the tweened frame at the playback time, between captured frames", () => {
    const records: ReplayRecord[] = [
      { kind: "snapshot", timeMs: 0, sessionId: "s", sequence: 0, body: { v: 1, ts: 0, vp: [100, 100, 1], wf: [{ id: 7, k: "s", f: [0, 0, 10, 10] }], an: [{ id: 7, kp: "transform.translation", b: 100, d: 1000, from: [0, 0], to: [80, 0] }] } },
      { kind: "mutation", timeMs: 2000, sessionId: "s", sequence: 1, body: { v: 1, ts: 2000 } },
    ];
    const t = buildTimeline(records);
    const x = (ms: number, animators?: []) => playbackStateAt(t, ms, { animators })!.wireframes[0]!.f[0];
    expect([50, 600, 1100, 1500].map((ms) => x(ms))).toEqual([0, 40, 0, 0]);
    expect(x(600, [])).toBe(0);
  });
});
