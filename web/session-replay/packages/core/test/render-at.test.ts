import { createCanvas } from "@napi-rs/canvas";
import { describe, expect, it } from "vitest";
import { renderAt } from "../src/render.js";
import { parseReplayData } from "../src/source.js";
import { buildTimeline } from "../src/timeline.js";
import type { ReplayRecord } from "../src/types.js";
import { fixtureBytes } from "./helpers.js";

const timeline = buildTimeline(await parseReplayData(fixtureBytes("replay-lab.session.json.gz")));

function pixels(timeMs: number, options = {}) {
  const vp = timeline.frames[0]!.viewport;
  const canvas = createCanvas(vp.width, vp.height);
  const state = renderAt(canvas.getContext("2d") as never, timeline, timeMs, options);
  return { state: state!, data: Buffer.from(canvas.getContext("2d").getImageData(0, 0, vp.width, vp.height).data) };
}

describe("renderAt", () => {
  const animationFrames = timeline.frames.filter((f) => f.screen === "AnimationViewController");
  const a = animationFrames[5]!;
  const b = animationFrames[6]!;
  const mid = (a.timeMs + b.timeMs) / 2;

  it("draws the same pixels for the same time, with no clock involved", () => {
    expect(pixels(mid).data.equals(pixels(mid).data)).toBe(true);
  });

  it("draws a tweened frame between two captured frames, and the captured frame when stepping", () => {
    const tweened = pixels(mid);
    expect(tweened.state.progress).toBeCloseTo(0.5, 1);
    expect(tweened.data.equals(pixels(a.timeMs).data)).toBe(false);
    expect(tweened.data.equals(pixels(b.timeMs).data)).toBe(false);
    expect(pixels(mid, { tweenMs: 0 }).data.equals(pixels(a.timeMs).data)).toBe(true);
  });

  it("draws declared motion from presentation frames: a scale about its anchor and a clipped scroll", () => {
    const records: ReplayRecord[] = [
      {
        kind: "snapshot",
        timeMs: 1000,
        sessionId: "s",
        sequence: 0,
        body: {
          v: 1,
          ts: 1000,
          vp: [100, 100, 1],
          wf: [
            { id: 1, k: "s", f: [0, 0, 100, 100], bg: "ffffff" },
            { id: 2, k: "s", f: [0, 40, 100, 20], cl: [0, 30, 100, 40], bg: "000000" },
            { id: 3, k: "s", f: [10, 80, 10, 10], bg: "000000" },
          ],
          sc: [1, 2, 2, 0, 0],
          an: [{ id: 3, kp: "transform.scale", b: 1000, d: 400, from: 1, to: 2, o: [10, 80] }],
        },
      },
      {
        kind: "mutation",
        timeMs: 1500,
        sessionId: "s",
        sequence: 1,
        body: { v: 1, ts: 1500, ss: [[1, 1100, 0, 0], [1, 1300, 0, 20]], sc: [1, 2, 2, 0, 20], up: [{ id: 2, f: [0, 20, 100, 20] }, { id: 3, f: [10, 80, 20, 20] }] },
      },
    ];
    const t = buildTimeline(records);
    const dark = (timeMs: number, x: number, y: number) => {
      const canvas = createCanvas(100, 100);
      const ctx = canvas.getContext("2d");
      renderAt(ctx as never, t, timeMs, { touches: false });
      return ctx.getImageData(x, y, 1, 1).data[0]! < 128;
    };
    expect([dark(1000, 50, 55), dark(1000, 50, 32)]).toEqual([true, false]);
    expect([dark(1200, 50, 55), dark(1200, 50, 32)]).toEqual([false, true]);
    expect([dark(1300, 50, 25), dark(1300, 50, 35)]).toEqual([false, true]);
    expect([dark(1000, 25, 85), dark(1200, 22, 82), dark(1400, 25, 85)]).toEqual([false, true, true]);
  });

  it("keeps text inside its frame when the viewer's font draws it wider than the app's did", () => {
    const value = "All the world’s knowledge";
    const inkOf = (frame: [number, number, number, number], canvasWidth: number, canvasHeight: number) => {
      const records: ReplayRecord[] = [{
        kind: "snapshot",
        timeMs: 1000,
        sessionId: "s",
        sequence: 0,
        body: {
          v: 1,
          ts: 1000,
          vp: [canvasWidth, canvasHeight, 1],
          wf: [
            { id: 1, k: "s", f: [0, 0, canvasWidth, canvasHeight], bg: "ffffff" },
            { id: 2, k: "t", f: frame, t: { v: value, c: "000000", s: 28, top: 1, ln: 0 } },
          ],
        },
      }];
      const canvas = createCanvas(canvasWidth, canvasHeight);
      renderAt(canvas.getContext("2d") as never, buildTimeline(records), 1000);
      const data = canvas.getContext("2d").getImageData(0, 0, canvasWidth, canvasHeight).data;
      const columns: number[] = [];
      const rows: number[] = [];
      for (let i = 0; i < data.length; i += 4) {
        if (data[i]! >= 128) continue;
        columns.push((i / 4) % canvasWidth);
        rows.push(Math.floor(i / 4 / canvasWidth));
      }
      return { width: Math.max(...columns) - Math.min(...columns) + 1, bottom: Math.max(...rows) };
    };
    const oneLineWidth = inkOf([10, 10, 1980, 44], 2000, 120).width;
    const narrower = Math.round(oneLineWidth / 1.15);

    const ink = inkOf([10, 10, narrower, 44], narrower + 20, 120);

    expect(oneLineWidth).toBeGreaterThan(100);
    expect(ink.bottom).toBeLessThanOrEqual(10 + 44);
  });

  it("draws top-aligned text from its frame's top at its own size when its lines fill the frame", () => {
    const records: ReplayRecord[] = [{
      kind: "snapshot",
      timeMs: 1000,
      sessionId: "s",
      sequence: 0,
      body: {
        v: 1,
        ts: 1000,
        vp: [400, 200, 1],
        wf: [
          { id: 1, k: "s", f: [0, 0, 400, 200], bg: "ffffff" },
          { id: 2, k: "t", f: [20, 40, 360, 77], t: { v: "We\nbelieve\nthat\nyou", c: "000000", s: 16, top: 1, ln: 0 } },
        ],
      },
    }];
    const ctx = createCanvas(400, 200).getContext("2d");
    const fonts: string[] = [];
    const recording = new Proxy(ctx, {
      get: (target, key) => { const value = Reflect.get(target, key); return typeof value === "function" ? value.bind(target) : value; },
      set: (target, key, value) => { if (key === "font") fonts.push(value); return Reflect.set(target, key, value); },
    });

    renderAt(recording as never, buildTimeline(records), 1000);

    const data = ctx.getImageData(0, 0, 400, 200).data;
    let firstInkRow = -1;
    for (let i = 0; i < data.length && firstInkRow < 0; i += 4) if (data[i]! < 128) firstInkRow = Math.floor(i / 4 / 400);
    expect(fonts.at(-1)).toMatch(/^16px /);
    expect(firstInkRow).toBeGreaterThanOrEqual(40);
    expect(firstInkRow).toBeLessThan(40 + 8);
  });

  it("draws a colour run, such as a link, in its own colour and the rest in the text's", () => {
    const records: ReplayRecord[] = [{
      kind: "snapshot",
      timeMs: 1000,
      sessionId: "s",
      sequence: 0,
      body: {
        v: 1,
        ts: 1000,
        vp: [400, 60, 1],
        wf: [
          { id: 1, k: "s", f: [0, 0, 400, 60], bg: "ffffff" },
          { id: 2, k: "t", f: [10, 10, 380, 40], t: { v: "Read our policy", c: "000000", s: 24, sp: [[9, 6, "0000ff"]] } },
        ],
      },
    }];
    const ctx = createCanvas(400, 60).getContext("2d");
    ctx.font = "24px sans-serif";
    const linkStartX = 10 + ctx.measureText("Read our ").width;

    renderAt(ctx as never, buildTimeline(records), 1000);

    const data = ctx.getImageData(0, 0, 400, 60).data;
    const blue: number[] = [];
    const dark: number[] = [];
    for (let i = 0; i < data.length; i += 4) {
      const [r, g, b] = [data[i]!, data[i + 1]!, data[i + 2]!];
      if (b > 150 && r < 100 && g < 100) blue.push((i / 4) % 400);
      else if (r < 100 && g < 100 && b < 100) dark.push((i / 4) % 400);
    }
    expect(blue.length).toBeGreaterThan(20);
    expect(dark.length).toBeGreaterThan(20);
    expect(Math.min(...blue)).toBeGreaterThan(Math.max(...dark) - 2);
    expect(Math.min(...blue)).toBeGreaterThan(linkStartX - 15);
  });

  it("stretches a line marked fit to its frame's width, within bounds, and leaves other text at its natural width", () => {
    const inkRight = (width: number, fit: boolean) => {
      const records: ReplayRecord[] = [{
        kind: "snapshot",
        timeMs: 1000,
        sessionId: "s",
        sequence: 0,
        body: {
          v: 1,
          ts: 1000,
          vp: [600, 60, 1],
          wf: [
            { id: 1, k: "s", f: [0, 0, 600, 60], bg: "ffffff" },
            { id: 2, k: "t", f: [10, 10, width, 40], t: { v: "Hello world", c: "000000", s: 24, ...(fit && { fit: 1 as const }) } },
          ],
        },
      }];
      const ctx = createCanvas(600, 60).getContext("2d");
      renderAt(ctx as never, buildTimeline(records), 1000);
      const data = ctx.getImageData(0, 0, 600, 60).data;
      let right = -1;
      for (let i = 0; i < data.length; i += 4) if (data[i]! < 128) right = Math.max(right, (i / 4) % 600);
      return right;
    };
    const natural = inkRight(500, false) - 10;

    expect(inkRight(Math.round(natural * 1.2), true)).toBeGreaterThan(10 + natural * 1.15);
    expect(inkRight(Math.round(natural * 1.2), false)).toBeLessThan(10 + natural + 2);
    expect(inkRight(Math.round(natural * 3), true)).toBeLessThan(10 + natural + 2);
  });

  it("draws text in the generic family its record hints, and in the default family without a hint", () => {
    const fontsFor = (ff?: "serif" | "mono" | "rounded") => {
      const records: ReplayRecord[] = [{
        kind: "snapshot",
        timeMs: 1000,
        sessionId: "s",
        sequence: 0,
        body: { v: 1, ts: 1000, vp: [240, 60, 1], wf: [{ id: 1, k: "t", f: [0, 0, 240, 60], t: { v: "Wikipedia", s: 20, ...(ff && { ff }) } }] },
      }];
      const ctx = createCanvas(240, 60).getContext("2d");
      const fonts: string[] = [];
      const recording = new Proxy(ctx, {
        get: (target, key) => { const value = Reflect.get(target, key); return typeof value === "function" ? value.bind(target) : value; },
        set: (target, key, value) => { if (key === "font") fonts.push(value); return Reflect.set(target, key, value); },
      });
      renderAt(recording as never, buildTimeline(records), 1000);
      return fonts;
    };

    expect(fontsFor("serif").every((f) => f.includes("ui-serif"))).toBe(true);
    expect(fontsFor("mono").every((f) => f.includes("ui-monospace"))).toBe(true);
    expect(fontsFor("rounded").every((f) => f.includes("ui-rounded"))).toBe(true);
    expect(fontsFor().some((f) => /ui-(serif|monospace|rounded)/.test(f))).toBe(false);
    expect(fontsFor().length).toBeGreaterThan(0);
  });
  it("draws text at its record's weight, at 600 for a bare bold flag, and unweighted otherwise", () => {
    const fontsFor = (t: { b?: 1; wt?: number }) => {
      const records: ReplayRecord[] = [{
        kind: "snapshot",
        timeMs: 1000,
        sessionId: "s",
        sequence: 0,
        body: { v: 1, ts: 1000, vp: [240, 60, 1], wf: [{ id: 1, k: "t", f: [0, 0, 240, 60], t: { v: "Data & Privacy", s: 20, ...t } }] },
      }];
      const ctx = createCanvas(240, 60).getContext("2d");
      const fonts: string[] = [];
      const recording = new Proxy(ctx, {
        get: (target, key) => { const value = Reflect.get(target, key); return typeof value === "function" ? value.bind(target) : value; },
        set: (target, key, value) => { if (key === "font") fonts.push(value); return Reflect.set(target, key, value); },
      });
      renderAt(recording as never, buildTimeline(records), 1000);
      return fonts;
    };

    expect(fontsFor({ b: 1, wt: 700 }).every((f) => f.startsWith("700 "))).toBe(true);
    expect(fontsFor({ b: 1 }).every((f) => f.startsWith("600 "))).toBe(true);
    expect(fontsFor({}).some((f) => /^\d+ /.test(f))).toBe(false);
    expect(fontsFor({}).length).toBeGreaterThan(0);
  });
});
