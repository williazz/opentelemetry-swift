import { createCanvas } from "@napi-rs/canvas";
import { describe, expect, it } from "vitest";
import { drawWireframe } from "../src/render.js";
import { buildTimeline } from "../src/timeline.js";
import { tileUrl, tilesFor, tweenMapCamera, videoTimeAt } from "../src/surfaces.js";
import type { MapCamera, ReplayRecord, Wireframe } from "../src/types.js";

const paris: MapCamera = { c: [48.8584, 2.2945], span: [0.0312, 0.03], ty: "standard" };

function draw(wf: Wireframe, tile?: (z: number, x: number, y: number) => unknown, nowMs?: number) {
  const canvas = createCanvas(100, 100);
  const ctx = canvas.getContext("2d");
  drawWireframe(ctx as never, wf, undefined, { nowMs, mapTiles: tile ? { tile: tile as never } : undefined });
  const data = ctx.getImageData(0, 0, 100, 100).data;
  return (x: number, y: number) => Array.from(data.slice((y * 100 + x) * 4, (y * 100 + x) * 4 + 3));
}

describe("map placeholders", () => {
  it("cover the frame with the tiles of the zoom that fits the recorded span", () => {
    const keys = tilesFor({ id: 1, k: "p", f: [0, 0, 440, 600], lb: "map", mp: paris });
    const zooms = new Set(keys.map((k) => k.z));
    expect([...zooms]).toEqual([14]);
    const column = Math.floor(((2.2945 + 180) / 360) * 2 ** 14);
    expect(keys.some((k) => k.x === column)).toBe(true);
    expect(keys.length).toBeGreaterThan(4);
    expect(keys.length).toBeLessThan(40);
  });

  it("draw tiles where the source has them, and a land colour with a grid where it doesn't", () => {
    const red = createCanvas(256, 256);
    const rctx = red.getContext("2d");
    rctx.fillStyle = "#ff0000";
    rctx.fillRect(0, 0, 256, 256);
    const wf: Wireframe = { id: 1, k: "p", f: [0, 0, 100, 100], lb: "map", mp: paris };
    expect(draw(wf, () => red)(50, 50)).toEqual([255, 0, 0]);
    const plain = draw(wf, () => undefined);
    expect(plain(1, 1)[0]).toBeGreaterThan(200);
    expect(plain(1, 1)).not.toEqual([229, 229, 234]);
  });

  it("fill with the land colour without a camera", () => {
    expect(draw({ id: 1, k: "p", f: [0, 0, 100, 100], lb: "map", bg: "#ffffff" })(5, 50)).toEqual([242, 239, 233]);
  });

  it("fill a map without a camera by its type, satellite and hybrid with imagery's tone", () => {
    const map = (mp: MapCamera): Wireframe => ({ id: 1, k: "p", f: [0, 0, 100, 100], lb: "map", mp });
    expect(draw(map({ ty: "satellite" }))(50, 50)).toEqual([115, 107, 92]);
    expect(draw(map({ ty: "hybrid", dk: 1 }))(50, 50)).toEqual([115, 107, 92]);
    expect(draw(map({ ty: "standard" }))(50, 50)).toEqual([242, 239, 233]);
    expect(draw(map({ ty: "standard", dk: 1 }))(50, 50)).toEqual([44, 44, 46]);
    expect(tilesFor(map({ ty: "satellite" }))).toEqual([]);
  });

  it("tween to and from a map without a camera without throwing", () => {
    const a: MapCamera = { c: [0, 0], span: [1, 1] };
    const b: MapCamera = { ty: "satellite" };
    expect(tweenMapCamera(a, b, 0.25)).toBe(a);
    expect(tweenMapCamera(a, b, 0.75)).toBe(b);
  });

  it("leave other GPU surfaces without a background transparent, so what is behind them shows", () => {
    const canvas = createCanvas(100, 100);
    const ctx = canvas.getContext("2d");
    drawWireframe(ctx as never, { id: 1, k: "p", f: [0, 0, 100, 100], lb: "opengl" });
    expect(ctx.getImageData(50, 50, 1, 1).data[3]).toBe(0);
  });

  it("move the centre linearly, the span geometrically and the heading the short way", () => {
    const a: MapCamera = { c: [0, 0], span: [1, 1], hd: 350 };
    const b: MapCamera = { c: [10, 20], span: [4, 4], hd: 10 };
    const mid = tweenMapCamera(a, b, 0.5);
    expect(mid.c).toEqual([5, 10]);
    expect(mid.span[0]).toBeCloseTo(2);
    expect(mid.hd).toBeCloseTo(0);
  });

  it("expand tile URL templates", () => {
    expect(tileUrl("https://{s}.tiles.example/{z}/{x}/{y}.png", { z: 3, x: 1, y: 2 })).toBe("https://a.tiles.example/3/1/2.png");
  });
});

describe("video placeholders", () => {
  it("advance a playing video's time from its anchor, and hold a paused one", () => {
    expect(videoTimeAt({ st: "play", t: 1000, at: 5000, r: 1, d: 60000 }, 7500)).toBe(3500);
    expect(videoTimeAt({ st: "play", t: 59000, at: 5000, r: 2, d: 60000 }, 9000)).toBe(60000);
    expect(videoTimeAt({ st: "pause", t: 1000, at: 5000, r: 0 }, 9000)).toBe(1000);
    expect(videoTimeAt({ st: "wait" }, 9000)).toBeUndefined();
  });

  it("anchor a playback time without `at` to the record that set it", () => {
    const video = (t: number): Wireframe => ({ id: 1, t: "placeholder", f: [0, 0, 10, 10], lb: "video", vd: { st: "play", t, r: 1 } });
    const records: ReplayRecord[] = [
      { kind: "snapshot", timeMs: 1000, sessionId: "s", sequence: 0, body: { v: 1, ts: 1000, vp: [100, 200, 3], wf: [video(0)] } },
      { kind: "mutation", timeMs: 2000, sessionId: "s", sequence: 1, body: { v: 1, ts: 2000, up: [{ id: 2, f: [0, 0, 1, 1] }] } },
      { kind: "mutation", timeMs: 3000, sessionId: "s", sequence: 2, body: { v: 1, ts: 3000, up: [{ id: 1, vd: { st: "play", t: 2500, r: 1 } }] } },
    ];
    const frames = buildTimeline(records).frames;
    expect(frames.map((f) => f.wireframes[0].vd?.at)).toEqual([1000, 1000, 3000]);
    expect(videoTimeAt(frames[1].wireframes[0].vd!, 2500)).toBe(1500);
  });

  it("fill with the surface's background, black by default", () => {
    expect(draw({ id: 1, k: "p", f: [0, 0, 100, 100], lb: "video", vd: { st: "pause", t: 0 } })(50, 30)).toEqual([0, 0, 0]);
    expect(draw({ id: 1, k: "p", f: [0, 0, 100, 100], lb: "opengl", bg: "102030" })(50, 30)).toEqual([16, 32, 48]);
    expect(draw({ id: 1, k: "p", f: [0, 0, 100, 100], lb: "web", bg: "102030" })(5, 50)).toEqual([229, 229, 234]);
  });
});
