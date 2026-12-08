import { describe, expect, it } from "vitest";
import { buildTimeline } from "../src/timeline.js";
import { lerpColor, playbackStateAt, tweenWireframes } from "../src/tween.js";
import type { Frame, ReplayRecord, Wireframe } from "../src/types.js";

const frame = (timeMs: number, wireframes: Wireframe[]): Frame => ({
  timeMs, kind: "snapshot", sequence: 0, viewport: { width: 100, height: 100, scale: 1 }, screen: null, wireframes,
});
const box = (id: number, x: number, extra: Partial<Wireframe> = {}): Wireframe => ({ id, k: "s", f: [x, 0, 10, 10], ...extra });

describe("tweenWireframes", () => {
  it("moves a wireframe present in both frames by id", () => {
    const [w] = tweenWireframes(frame(0, [box(1, 0, { op: 0.2 })]), frame(100, [box(1, 100)]), 0.25);
    expect(w!.f).toEqual([25, 0, 10, 10]);
    expect(w!.op).toBeCloseTo(0.4);
  });

  it("blends colours, including a colour against none", () => {
    expect(lerpColor("000000", "ffffff", 0.5)).toBe("808080ff");
    expect(lerpColor(undefined, "ff000080", 0.5)).toBe("ff000040");
    const [w] = tweenWireframes(frame(0, [box(1, 0, { bg: "0072b2", t: { v: "a", c: "000000", s: 10 } })]), frame(1, [box(1, 0, { bg: "e69f00", t: { v: "b", c: "ffffff", s: 20 } })]), 0.5);
    expect(w!.bg).toBe("738959ff");
    expect(w!.t).toEqual({ v: "b", c: "808080ff", s: 15 });
  });

  it("fades out removed wireframes in place and fades in added ones", () => {
    const out = tweenWireframes(frame(0, [box(1, 0), box(2, 0), box(3, 0)]), frame(1, [box(1, 0), box(4, 0), box(3, 0)]), 0.25);
    expect(out.map((w) => [w.id, w.op ?? 1])).toEqual([[1, 1], [2, 0.75], [4, 0.25], [3, 1]]);
  });

  it("crossfades text whose string changed under the same id instead of sliding it", () => {
    const from = frame(0, [box(1, 0, { k: "t", t: { v: "Data & Privacy", s: 28 } })]);
    const to = frame(1, [box(1, 80, { k: "t", t: { v: "Read in more than 300 languages", s: 28 } })]);
    const out = tweenWireframes(from, to, 0.25);
    expect(out.map((w) => [w.t?.v, w.f[0], w.op])).toEqual([["Data & Privacy", 0, 0.75], ["Read in more than 300 languages", 80, 0.25]]);
  });

  it("crossfades an image whose content changed and still moves an unchanged one", () => {
    const out = tweenWireframes(frame(0, [box(1, 0, { k: "i", im: "a" }), box(2, 0, { k: "i", im: "c" })]),
      frame(1, [box(1, 40, { k: "i", im: "b" }), box(2, 40, { k: "i", im: "c" })]), 0.5);
    expect(out.map((w) => [w.id, w.im, w.f[0], w.op ?? 1])).toEqual([[1, "a", 0, 0.5], [1, "b", 40, 0.5], [2, "c", 20, 1]]);
  });

  it("returns the endpoint frames unchanged at 0 and 1", () => {
    const a = frame(0, [box(1, 0)]);
    const b = frame(1, [box(1, 9)]);
    expect(tweenWireframes(a, b, 0)).toBe(a.wireframes);
    expect(tweenWireframes(a, b, 1)).toBe(b.wireframes);
  });
});

describe("playbackStateAt", () => {
  it("hides a drawn placeholder for its first moments on screen, and shows it once it has lasted", () => {
    const drawn = (id: number): Wireframe => ({ id, k: "t", f: [0, 0, 50, 10], lb: "drawn", t: { m: 5, s: 10 } });
    const hidden = (id: number): Wireframe => ({ id, k: "t", f: [0, 20, 50, 10], lb: "hidden", t: { m: 5, s: 10 } });
    const records: ReplayRecord[] = [
      { kind: "snapshot", timeMs: 1000, sessionId: "s", sequence: 0, body: { v: 1, ts: 1000, vp: [100, 100, 1], wf: [hidden(2)] } },
      { kind: "mutation", timeMs: 2000, sessionId: "s", sequence: 1, body: { v: 1, ts: 2000, add: [[2, drawn(1)]] } },
      { kind: "mutation", timeMs: 5000, sessionId: "s", sequence: 2, body: { v: 1, ts: 5000, rm: [9] } },
    ];
    const ids = (ms: number) => playbackStateAt(buildTimeline(records), ms, { maxTweenMs: 0 })!.wireframes.map((w) => w.id);

    expect(ids(2000)).toEqual([2]);
    expect(ids(2000 + 1499)).toEqual([2]);
    expect(ids(2000 + 1500)).toEqual([2, 1]);
    expect(ids(1000)).toEqual([2]);
  });

  const snap = (timeMs: number, x: number, sequence: number): ReplayRecord => ({
    kind: "snapshot", timeMs, sessionId: "s", sequence, body: { v: 1, ts: timeMs, vp: [100, 100, 1], wf: [box(1, x)] },
  });
  const t = buildTimeline([snap(0, 0, 0), snap(250, 100, 1), snap(3250, 200, 2)]);
  const x = (ms: number, maxTweenMs?: number) => playbackStateAt(t, ms, { maxTweenMs })!.wireframes[0]!.f[0];

  it("interpolates linearly across a gap shorter than maxTweenMs, as samples of one motion", () => {
    expect([0, 125, 250].map((ms) => x(ms))).toEqual([0, 50, 100]);
  });

  it("holds a frame through a long gap and eases into the next over the last maxTweenMs", () => {
    expect(x(1000)).toBe(100);
    expect(x(3250 - 450)).toBe(100);
    expect(x(3250 - 225)).toBeCloseTo(150);
    expect(x(3250 - 100)).toBeGreaterThan(190);
    expect(x(3250)).toBe(200);
  });

  it("steps when maxTweenMs is 0 and clamps outside the session", () => {
    expect(x(125, 0)).toBe(0);
    expect(x(-50)).toBe(0);
    expect(x(99999)).toBe(200);
  });
});
