import { describe, expect, it } from "vitest";
import { animationProgress, animationValue, cubicBezier, type DeclaredAnimation } from "../src/animation.js";
import { buildTimeline } from "../src/timeline.js";
import { playbackStateAt } from "../src/tween.js";
import type { ReplayRecord } from "../src/types.js";

describe("declared animations", () => {
  it("evaluates timing curves like CSS", () => {
    expect(cubicBezier([0, 0, 1, 1], 0.3)).toBeCloseTo(0.3);
    expect(cubicBezier([0.42, 0, 0.58, 1], 0.5)).toBeCloseTo(0.5);
    expect(cubicBezier([0.42, 0, 1, 1], 0.5)).toBeLessThan(0.5);
  });

  it("runs repeats and autoreverse, then stops", () => {
    const a: DeclaredAnimation = { id: 1, kp: "opacity", b: 1000, d: 100, from: 0, to: 1, tf: "linear", rc: 2, ar: true };
    expect([999, 1025, 1125, 1225, 1400].map((t) => { const p = animationProgress(a, t); return p === undefined ? p : Math.round(p * 1000) / 1000; })).toEqual([undefined, 0.25, 0.75, 0.25, undefined]);
  });

  it("interpolates keyframes at their key times", () => {
    const a: DeclaredAnimation = { id: 1, kp: "position", b: 0, d: 1, kf: [[0, 0], [10, 0], [10, 20]], kt: [0, 0.5, 1] };
    expect(animationValue(a, 0.25)).toEqual([5, 0]);
    expect(animationValue(a, 0.75)).toEqual([10, 10]);
  });

  it("overrides the tweened frame at the playback time, between captured frames", () => {
    const records: ReplayRecord[] = [
      { kind: "snapshot", timeMs: 0, sessionId: "s", sequence: 0, body: { v: 1, ts: 0, vp: [100, 100, 1], wf: [{ id: 7, k: "s", f: [0, 0, 10, 10] }], an: [{ id: 7, kp: "transform.translation.x", b: 100, d: 1000, from: 0, to: 80, tf: "linear" }] } },
      { kind: "mutation", timeMs: 2000, sessionId: "s", sequence: 1, body: { v: 1, ts: 2000 } },
    ];
    const t = buildTimeline(records);
    const x = (ms: number, animators?: []) => playbackStateAt(t, ms, { animators })!.wireframes[0]!.f[0];
    expect([50, 600, 1100, 1500].map((ms) => x(ms))).toEqual([0, 40, 0, 0]);
    expect(x(600, [])).toBe(0);
  });
});
