import { createCanvas } from "@napi-rs/canvas";
import { describe, expect, it } from "vitest";
import { renderAt } from "../src/render.js";
import { buildTimeline } from "../src/timeline.js";
import type { ReplayRecord, Wireframe } from "../src/types.js";

function render(wireframes: Wireframe[], width = 100, height = 40) {
  const records: ReplayRecord[] = [
    { kind: "snapshot", timeMs: 1000, sessionId: "s", sequence: 0, body: { v: 1, ts: 1000, vp: [width, height, 1], wf: wireframes } },
  ];
  const canvas = createCanvas(width, height);
  const ctx = canvas.getContext("2d");
  renderAt(ctx as never, buildTimeline(records), 1000, { touches: false });
  const at = (x: number, y: number) => [...ctx.getImageData(x, y, 1, 1).data.slice(0, 4)];
  return { at, bytes: Buffer.from(ctx.getImageData(0, 0, width, height).data) };
}

describe("shapes", () => {
  it("draws an axial gradient between its unit points instead of its stand-in fill", () => {
    const { at } = render([{ id: 1, k: "s", f: [0, 0, 100, 40], bg: "800080", gr: { ty: "a", c: ["ff0000", "0000ff"], l: [0, 1], p: [0, 0.5, 1, 0.5] } }]);
    const left = at(2, 20);
    const right = at(97, 20);
    expect(left[0]!).toBeGreaterThan(230);
    expect(left[2]!).toBeLessThan(25);
    expect(right[2]!).toBeGreaterThan(230);
    expect(right[0]!).toBeLessThan(25);
  });

  it("draws a translucent gradient over the shape's own background", () => {
    const { at } = render([{ id: 1, k: "s", f: [0, 0, 100, 40], bg: "00ff00", gr: { ty: "a", c: ["00000000", "000000"], p: [0.5, 0, 0.5, 1] } }]);
    expect(at(50, 1)[1]!).toBeGreaterThan(230);
    expect(at(50, 38)[1]!).toBeLessThan(25);
  });

  it("draws radial and conic gradients from the start point", () => {
    const radial = render([{ id: 1, k: "s", f: [0, 0, 100, 40], gr: { ty: "r", c: ["ffffff", "000000"], p: [0.5, 0.5, 1, 1] } }]);
    expect(radial.at(50, 20)[0]!).toBeGreaterThan(230);
    expect(radial.at(99, 39)[0]!).toBeLessThan(40);
    const conic = render([{ id: 1, k: "s", f: [0, 0, 100, 40], gr: { ty: "c", c: ["ff0000", "0000ff"], p: [0.5, 0.5, 1, 0.5] } }]);
    expect(conic.at(80, 22)[0]!).toBeGreaterThan(conic.at(80, 22)[2]!);
  });

  it("draws a shape without a gradient exactly as before", () => {
    const plain: Wireframe = { id: 1, k: "s", f: [10, 5, 80, 30], bg: "336699", cr: 8, bc: "000000", bw: 2 };
    const before = render([plain]).bytes;
    const withEmpty = render([{ ...plain }]).bytes;
    expect(withEmpty.equals(before)).toBe(true);
    expect(render([plain]).at(50, 20)).toEqual([0x33, 0x66, 0x99, 255]);
  });
});

describe("paths", () => {
  it("strokes a path from the frame's origin instead of filling the rectangle", () => {
    const { at } = render([{ id: 1, k: "s", f: [10, 0, 80, 40], bg: "ff0000", pa: { d: "M0 20L80 20", sc: "0000ff", lw: 4 } }]);
    expect(at(50, 20).slice(0, 3)).toEqual([0, 0, 255]);
    expect(at(50, 5).slice(0, 3)).toEqual([255, 255, 255]);
  });

  it("fills a path with curves under the even-odd rule", () => {
    const ring = "M0 0L40 0L40 40L0 40ZM10 10L30 10L30 30L10 30Z";
    const evenOdd = render([{ id: 1, k: "s", f: [0, 0, 40, 40], pa: { d: ring, fc: "000000", eo: 1 } }], 40, 40);
    expect(evenOdd.at(20, 20).slice(0, 3)).toEqual([255, 255, 255]);
    expect(evenOdd.at(5, 5).slice(0, 3)).toEqual([0, 0, 0]);
    const curve = render([{ id: 1, k: "s", f: [0, 0, 40, 40], pa: { d: "M0 40Q20 -40 40 40C30 40 10 40 0 40Z", fc: "000000" } }], 40, 40);
    expect(curve.at(20, 30).slice(0, 3)).toEqual([0, 0, 0]);
    expect(curve.at(2, 2).slice(0, 3)).toEqual([255, 255, 255]);
  });

  it("draws the stand-in rectangle when privacy removed the path data", () => {
    const { at } = render([{ id: 1, k: "s", f: [0, 0, 40, 40], bg: "ff0000", pa: { fc: "ff0000" } }], 40, 40);
    expect(at(20, 20).slice(0, 3)).toEqual([255, 0, 0]);
  });
});

describe("text fitting", () => {
  const text = (t: Record<string, unknown>) => render([{ id: 1, k: "t", f: [0, 0, 100, 20], t: { v: "This sentence shrinks a great deal to fit", c: "000000", s: 17, ...t } }], 140, 20);
  const inkRight = (r: ReturnType<typeof render>) => {
    let right = -1;
    for (let x = 0; x < 140; x++) for (let y = 0; y < 20; y++) if (r.at(x, y)[0]! < 128) right = Math.max(right, x);
    return right;
  };

  const inkHeight = (t: Record<string, unknown>) => {
    const r = render([{ id: 1, k: "t", f: [0, 0, 100, 20], t: { c: "000000", s: 17, ...t } }], 140, 20);
    let top = 20;
    let bottom = -1;
    for (let x = 0; x < 140; x++) for (let y = 0; y < 20; y++) if (r.at(x, y)[0]! < 128) { top = Math.min(top, y); bottom = Math.max(bottom, y); }
    return bottom - top;
  };

  it("ellipsizes a line-limited record without ms or tr at its own size when shrinking can't fit it", () => {
    expect(inkRight(text({}))).toBeLessThanOrEqual(101);
    expect(inkRight(text({ ln: 1 }))).toBeLessThanOrEqual(101);
    expect(inkHeight({ v: "H".repeat(30) })).toBe(inkHeight({ v: "HH" }));
  });

  it("still shrinks a record without ms or tr that shrinking fits, and spills one without a line limit", () => {
    expect(inkHeight({ v: "H".repeat(10) })).toBeLessThan(inkHeight({ v: "HH" }));
    expect(inkRight(text({ ln: 0 }))).toBeGreaterThan(110);
  });

  it("shrinks to the floor ms allows and then ellipsizes inside the frame", () => {
    expect(inkRight(text({ ms: 0.3 }))).toBeLessThanOrEqual(101);
    expect(inkRight(text({ ms: 0.6 }))).toBeLessThanOrEqual(101);
  });

  it("truncates without shrinking when the record says how it truncates but not that it shrinks", () => {
    expect(inkHeight({ v: "H".repeat(30), tr: "c" })).toBe(inkHeight({ v: "HH" }));
  });

  it("cuts at the head, the middle or hard when the record says so", () => {
    for (const tr of ["h", "m", "c"]) expect(inkRight(text({ ms: 0.6, tr }))).toBeLessThanOrEqual(101);
  });
});

describe("label fill", () => {
  it("draws a text record's fill behind its text", () => {
    const { at } = render([{ id: 1, k: "t", f: [0, 0, 100, 40], bg: "008080", t: { v: "Hi", c: "ffffff", s: 12 } }]);
    expect(at(95, 3).slice(0, 3)).toEqual([0, 128, 128]);
  });

  it("draws a text record without a fill exactly as before", () => {
    const text = { id: 1, k: "t", f: [0, 0, 100, 40], t: { v: "Hello", c: "000000", s: 17 } } as Wireframe;
    const under = { id: 2, k: "s", f: [0, 0, 100, 40], bg: "ff0000" } as Wireframe;
    const { at } = render([under, text]);
    expect(at(95, 3).slice(0, 3)).toEqual([255, 0, 0]);
  });

  it("clips a wireframe to its clip path, with the even-odd rule", () => {
    const ring = "M50 0C77.6 0 100 22.4 100 50C100 77.6 77.6 100 50 100C22.4 100 0 77.6 0 50C0 22.4 22.4 0 50 0Z"
      + "M50 30C61 30 70 39 70 50C70 61 61 70 50 70C39 70 30 61 30 50C30 39 39 30 50 30Z";
    const { at } = render([{ id: 1, k: "s", f: [0, 0, 100, 100], bg: "ff0000", cp: { o: [0, 0], d: ring, eo: 1 } }], 100, 100);
    expect(at(50, 15)[1]!).toBeLessThan(25);
    expect(at(50, 50)[1]!).toBeGreaterThan(230);
    expect(at(2, 2)[1]!).toBeGreaterThan(230);
  });

  it("draws a wireframe unclipped when its clip path can't be traced", () => {
    const { at } = render([{ id: 1, k: "s", f: [0, 0, 100, 40], bg: "ff0000", cp: { o: [0, 0], d: "M0 0A10 10 0 0 1 20 20Z" } }]);
    expect(at(90, 30)[1]!).toBeLessThan(25);
  });
});
