import { describe, expect, it } from "vitest";
import {
  animationProgress,
  animationValue,
  applyKeyPathDelta,
  cubicBezier,
  scrollOffsetAt,
  springProgress,
  type DeclaredAnimation,
  type Spring,
} from "../src/animation.js";
import { buildTimeline } from "../src/timeline.js";
import { playbackStateAt } from "../src/tween.js";
import type { MutationBody, Rect, ReplayRecord, SnapshotBody, Wireframe } from "../src/types.js";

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

  it("runs repeats and autoreverse, clamped to the active span", () => {
    const a: DeclaredAnimation = { id: 1, kp: "opacity", b: 1000, d: 100, from: 0, to: 1, rc: 2, ar: true };
    expect([900, 1025, 1125, 1225, 1400].map((t) => rounded(animationProgress(a, t)))).toEqual([0, 0.25, 0.75, 0.25, 0]);
    expect(animationProgress({ ...a, rc: 1, ar: false }, 5000)).toBe(1);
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
    expect(animationProgress(a, 2500)).toBeCloseTo(springProgress(underdamped, 1.5)!, 12);
    expect(animationValue(a, springProgress(underdamped, 0.3)!) as number).toBeGreaterThan(1);
  });

  it("rejects a spring without positive mass and stiffness", () => {
    expect(springProgress([0, 100, 10, 0], 0.1)).toBeUndefined();
    expect(animationProgress({ id: 1, kp: "opacity", b: 0, d: 100, from: 0, to: 1, sp: [1, 0, 1, 0] }, 50)).toBeUndefined();
  });
});

describe("key path deltas", () => {
  const w: Wireframe = { id: 1, k: "s", f: [10, 20, 40, 60], cl: [10, 20, 40, 60], op: 0.5, cr: 4, bg: "102030ff" };
  const layer: Rect = [0, 0, 100, 100];
  const centre = [30, 50] as const;
  const delta = (kp: string, before: unknown, after: unknown, anchor = centre, l = layer) => applyKeyPathDelta(w, kp, before as never, after as never, anchor, l);

  it("shifts by the change in position and translation, never to the value", () => {
    expect(delta("position", [200, 200], [210, 195]).f).toEqual([20, 15, 40, 60]);
    expect(delta("transform.translation", [5, 5], [5, 25]).f).toEqual([10, 40, 40, 60]);
  });

  it("multiplies opacity by the ratio", () => {
    expect(delta("opacity", 0.8, 0.4).op).toBeCloseTo(0.25);
  });

  it("scales by the ratio about the anchor", () => {
    expect(delta("transform.scale", 0.5, 1, [10, 20]).f).toEqual([10, 20, 80, 120]);
    expect(delta("transform.scale", [1, 2], [2, 2], [0, 0]).f).toEqual([20, 20, 80, 60]);
    expect(delta("transform.scale", 0.5, 1, [10, 20]).cr).toBe(8);
  });

  it("turns by the change in rotation about the anchor", () => {
    const turned = delta("transform.rotation", 0.5, 0.5 + Math.PI / 2, [30, 20]);
    expect(turned.f.map((v) => Math.round(v))).toEqual([-20, -10, 40, 60]);
    expect(turned.rot).toBeCloseTo(Math.PI / 2);
  });

  it("adds the change in size, colour and corner radius", () => {
    expect(delta("bounds.size", [100, 100], [110, 90]).f).toEqual([5, 25, 50, 50]);
    expect(delta("backgroundColor", "#000000", "#100000").bg).toBe("202030ff");
    expect(delta("cornerRadius", 10, 16).cr).toBe(10);
  });

  it("moves a clip inside the layer with it and keeps any other", () => {
    expect(delta("transform.translation", [0, 0], [5, 0]).cl).toEqual([15, 20, 40, 60]);
    expect(delta("transform.translation", [0, 0], [5, 0], centre, [20, 20, 10, 10]).cl).toEqual([10, 20, 40, 60]);
  });

  it("ignores key paths outside the whitelist", () => {
    for (const kp of ["position.x", "transform.translation.x", "bounds", "zPosition"]) expect(delta(kp, 0, 5)).toBe(w);
  });
});

const square = (id: number, f: Rect, extra: Partial<Wireframe> = {}): Wireframe => ({ id, k: "s", f, ...extra });

function timeline(snapshot: Partial<SnapshotBody>, ...mutations: [number, Partial<MutationBody>][]) {
  const records: ReplayRecord[] = [
    { kind: "snapshot", timeMs: 1000, sessionId: "s", sequence: 0, body: { v: 1, ts: 1000, vp: [100, 100, 1], wf: [], ...snapshot } },
    ...mutations.map(([ts, body], i): ReplayRecord => ({ kind: "mutation", timeMs: ts, sessionId: "s", sequence: i + 1, body: { v: 1, ts, ...body } })),
  ];
  return buildTimeline(records);
}

const at = (t: ReturnType<typeof buildTimeline>, ms: number, id: number) => playbackStateAt(t, ms)!.wireframes.find((w) => w.id === id)!;

describe("declaredAnimator", () => {
  it("applies the change since the frame's ts, clamped to the animation's span", () => {
    const t = timeline({
      ts: 1000,
      wf: [square(7, [40, 0, 10, 10])],
      an: [{ id: 7, kp: "transform.translation", b: 500, d: 1000, from: [0, 0], to: [80, 0] }],
    }, [5000, {}]);
    expect([1000, 1250, 1500, 3000].map((ms) => at(t, ms, 7).f[0])).toEqual([40, 60, 80, 80]);
    expect(playbackStateAt(t, 1250, { animators: [] })!.wireframes[0]!.f[0]).toBe(40);
  });

  it("does nothing before the animation begins", () => {
    const t = timeline({ wf: [square(7, [0, 0, 10, 10])], an: [{ id: 7, kp: "opacity", b: 2000, d: 1000, from: 1, to: 0 }] }, [5000, {}]);
    expect(at(t, 1900, 7).op).toBeUndefined();
    expect(at(t, 2500, 7).op).toBeCloseTo(0.5);
  });

  it("moves the wireframes id through n in paint order, and size only the layer's own", () => {
    const wf = [square(1, [0, 0, 100, 100]), square(2, [10, 10, 20, 20]), square(3, [12, 12, 5, 5]), square(4, [50, 50, 10, 10])];
    const t = timeline({
      wf,
      an: [
        { id: 2, n: 3, kp: "position", b: 1000, d: 1000, from: [20, 20], to: [30, 20] },
        { id: 2, kp: "bounds.size", b: 1000, d: 1000, from: [20, 20], to: [30, 20] },
      ],
    }, [5000, {}]);
    const s = playbackStateAt(t, 2000)!.wireframes;
    expect(s.map((w) => w.f)).toEqual([[0, 0, 100, 100], [15, 10, 30, 20], [22, 12, 5, 5], [50, 50, 10, 10]]);
  });

  it("scales about the anchor at ts, then moves the anchor", () => {
    const t = timeline({
      wf: [square(1, [0, 0, 10, 10])],
      an: [
        { id: 1, kp: "transform.translation", b: 1000, d: 1000, from: [0, 0], to: [50, 0] },
        { id: 1, kp: "transform.scale", b: 1000, d: 1000, from: 1, to: 2, o: [0, 0] },
      ],
    }, [5000, {}]);
    expect(at(t, 2000, 1).f).toEqual([50, 0, 20, 20]);
  });

  it("skips the blend toward the next frame for what it moves", () => {
    const t = timeline({
      wf: [square(1, [0, 0, 10, 10]), square(2, [0, 50, 10, 10])],
      an: [{ id: 1, kp: "transform.translation", b: 1000, d: 400, from: [0, 0], to: [40, 0] }],
    }, [1400, { up: [{ id: 1, f: [40, 0, 10, 10] }, { id: 2, f: [40, 50, 10, 10] }] }]);
    expect(at(t, 1200, 1).f[0]).toBeCloseTo(20);
    expect(at(t, 1200, 2).f[0]).toBeCloseTo(20);
    expect(at(t, 1400, 1).f[0]).toBe(40);
  });
});

describe("scroll", () => {
  const wf = [square(1, [0, 0, 100, 100]), square(2, [0, 0, 100, 40], { cl: [0, 0, 100, 100] }), square(3, [0, 40, 100, 40], { cl: [0, 0, 100, 100] })];

  it("interpolates offsets linearly", () => {
    expect(scrollOffsetAt([[0, 0, 0], [100, 0, 50], [200, 0, 50]], 50)).toEqual([0, 25]);
    expect(scrollOffsetAt([[0, 0, 0], [100, 0, 50]], 500)).toEqual([0, 50]);
  });

  it("shifts the range by the offset change since ts from display-rate samples, keeping each clip", () => {
    const t = timeline(
      { wf, sc: [1, 2, 3, 0, 0] },
      [1500, { ss: [[1, 1100, 0, 0], [1, 1200, 0, 20], [1, 1300, 0, 30]], sc: [1, 2, 3, 0, 30], up: [{ id: 2, f: [0, -30, 100, 40] }, { id: 3, f: [0, 10, 100, 40] }] }],
    );
    expect(at(t, 1150, 2).f[1]).toBeCloseTo(-10);
    expect(at(t, 1250, 3).f[1]).toBeCloseTo(15);
    expect(at(t, 1250, 3).cl).toEqual([0, 0, 100, 100]);
    expect(at(t, 1250, 1).f).toEqual([0, 0, 100, 100]);
    expect(at(t, 1500, 2).f[1]).toBe(-30);
  });

  it("replaces the whole list when a mutation carries sc, and keeps it when it doesn't", () => {
    const t = timeline({ wf, sc: [[1, 2, 2, 0, 0], [9, 3, 3, 0, 0]] }, [2000, {}], [3000, { sc: [[1, 2, 2, 0, 10]] }]);
    expect(t.frames[1]!.scroll).toEqual(t.frames[0]!.scroll);
    expect(t.frames[2]!.scroll).toEqual([{ container: 1, first: 2, last: 2, x: 0, y: 10 }]);
  });

  it("drops every container when a mutation's sc is empty", () => {
    const t = timeline({ wf, sc: [[1, 2, 3, 0, 0]] }, [2000, { sc: [] }], [3000, {}]);
    expect(t.frames[1]!.scroll).toEqual([]);
    expect(t.frames[2]!.scroll).toEqual([]);
    expect(at(t, 2500, 2).f).toEqual([0, 0, 100, 40]);
  });

  it("drops malformed tuples", () => {
    const t = timeline({ wf, sc: [[1, 2, 2, 0], [1, 2, 2, 0, "x"]] as never }, [2000, { ss: [1, "a", 0, 0] as never }]);
    expect(t.frames[0]!.scroll).toBeUndefined();
    expect(t.scrollOffsets?.size).toBe(0);
  });
});
