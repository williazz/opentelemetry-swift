import { describe, expect, it } from "vitest";
import { applyMutation, buildTimeline, frameIndexAt, touchesNear } from "../src/timeline.js";
import type { ReplayRecord, Wireframe } from "../src/types.js";

const shape = (id: number, x = 0, extra: Partial<Wireframe> = {}): Wireframe => ({ id, k: "s", f: [x, 0, 10, 10], bg: "ffffff", ...extra });
const ids = (list: Wireframe[]) => list.map((w) => w.id);

describe("applyMutation", () => {
  it("removes, then adds after previousId (null means first), then updates", () => {
    const before = [shape(1), shape(2), shape(3)];
    const after = applyMutation(before, { rm: [2], add: [[null, shape(9)], [3, shape(4)], [1, shape(5)]], up: [{ id: 3, f: [7, 7, 7, 7] }] });
    expect(ids(after)).toEqual([9, 1, 5, 3, 4]);
    expect(after.find((w) => w.id === 3)!.f).toEqual([7, 7, 7, 7]);
    expect(ids(before)).toEqual([1, 2, 3]);
  });

  it("deletes a key whose update value is null and ignores updates to unknown ids", () => {
    const after = applyMutation([shape(1, 0, { cr: 4, op: 0.5 })], { up: [{ id: 1, cr: null }, { id: 42, op: 0 }] });
    expect(after).toEqual([{ id: 1, k: "s", f: [0, 0, 10, 10], bg: "ffffff", op: 0.5 }]);
  });
});

function snapshot(timeMs: number, wf: Wireframe[], sequence: number, extra: object = {}): ReplayRecord {
  return { kind: "snapshot", timeMs, sessionId: "s", sequence, body: { v: 1, ts: timeMs, vp: [100, 200, 3], scr: "Home", wf, ...extra } };
}

describe("buildTimeline", () => {
  it("rebuilds every frame from a snapshot and its mutations, in sequence order", () => {
    const records: ReplayRecord[] = [
      { kind: "mutation", timeMs: 1500, sessionId: "s", sequence: 2, body: { v: 1, ts: 1500, scr: "Detail", rm: [1] } },
      snapshot(1000, [shape(1), shape(2)], 0),
      { kind: "mutation", timeMs: 1250, sessionId: "s", sequence: 1, body: { v: 1, ts: 1250, up: [{ id: 2, f: [50, 0, 10, 10] }], tch: [[1240, 0, 5, 6]] } },
      { kind: "snapshot", timeMs: 900, sessionId: "other", sequence: 0, body: { v: 1, ts: 900, vp: [1, 1, 1], wf: [] } },
    ];
    const t = buildTimeline(records, "s");
    expect(t.frames.map((f) => [f.timeMs, f.kind, f.screen, ids(f.wireframes)])).toEqual([
      [1000, "snapshot", "Home", [1, 2]],
      [1250, "mutation", "Home", [1, 2]],
      [1500, "mutation", "Detail", [2]],
    ]);
    expect(t.frames[1]!.wireframes[1]!.f[0]).toBe(50);
    expect(t.touches).toEqual([{ timeMs: 1240, phase: 0, x: 5, y: 6 }]);
    expect([t.startMs, t.endMs, t.gaps]).toEqual([1000, 1500, []]);
  });

  it("drops mutations before the first snapshot and reports sequence gaps", () => {
    const t = buildTimeline([
      { kind: "mutation", timeMs: 900, sessionId: "s", sequence: 0, body: { v: 1, ts: 900, rm: [1] } },
      snapshot(1000, [shape(1)], 1),
      snapshot(2000, [shape(1)], 4),
    ]);
    expect(t.frames.map((f) => f.timeMs)).toEqual([1000, 2000]);
    expect(t.gaps).toEqual([[1, 4]]);
  });

  it("prefers app.screen.name over the view controller name", () => {
    const t = buildTimeline([{ ...snapshot(1000, [shape(1)], 0), screen: "home" }]);
    expect(t.frames[0]!.screen).toBe("home");
  });

  it("reads click events as touches, converting pixels to points by the frame's scale", () => {
    const t = buildTimeline([
      snapshot(1000, [shape(1)], 0),
      { kind: "click", timeMs: 1100, sessionId: "s", body: { x: 30, y: 60 } },
    ]);
    expect(t.touches).toEqual([{ timeMs: 1100, phase: 2, x: 10, y: 20 }]);
    expect(t.endMs).toBe(1100);
  });

  it("skips a click that a body touch sample already marks", () => {
    const t = buildTimeline([
      snapshot(1000, [shape(1)], 0, { tch: [[1090, 2, 10, 20]] }),
      { kind: "click", timeMs: 1100, sessionId: "s", body: { x: 31, y: 61 } },
      { kind: "click", timeMs: 1500, sessionId: "s", body: { x: 150, y: 300 } },
    ]);
    expect(t.touches.map((x) => [x.timeMs, x.x, x.y])).toEqual([[1090, 10, 20], [1500, 50, 100]]);
  });

  it("finds the frame showing at a time and the touches just before it", () => {
    const t = buildTimeline([snapshot(1000, [], 0, { tch: [[1000, 0, 1, 1], [1600, 2, 1, 1]] }), snapshot(2000, [], 1)]);
    expect([999, 1000, 1999, 2000, 9999].map((ms) => frameIndexAt(t, ms))).toEqual([-1, 0, 0, 1, 1]);
    expect(touchesNear(t, 1700, 701).map((x) => x.timeMs)).toEqual([1000, 1600]);
    expect(touchesNear(t, 1700, 200).map((x) => x.timeMs)).toEqual([1600]);
  });
});
