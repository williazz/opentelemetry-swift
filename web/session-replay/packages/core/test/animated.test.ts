import { createCanvas, ImageData } from "@napi-rs/canvas";
import { describe, expect, it } from "vitest";
import { animationFrameIndex, animationSources, decodeAnimation, loadAnimation, timelineAssets, type FrameMaker } from "../src/asset.js";
import { decodeGif } from "../src/gif.js";
import { renderAt } from "../src/render.js";
import { buildTimeline } from "../src/timeline.js";
import type { ReplayRecord, Wireframe } from "../src/types.js";

const RED = 1;
const BLUE = 2;
const PALETTE = [[255, 255, 255], [255, 0, 0], [0, 0, 255], [0, 255, 0]];

interface Frame {
  pixels: number[];
  rect?: [left: number, top: number, width: number, height: number];
  delayCs?: number;
  disposal?: number;
  transparent?: number;
  interlaced?: boolean;
}

/** Encodes a GIF with a 4-colour table, clearing the LZW table every two codes so every code stays 3 bits. */
function gif(width: number, height: number, frames: Frame[]): Uint8Array {
  const out: number[] = [..."GIF89a"].map((c) => c.charCodeAt(0));
  const u16 = (v: number) => out.push(v & 255, v >> 8);
  u16(width);
  u16(height);
  out.push(0x81, 0, 0, ...PALETTE.flat());
  for (const f of frames) {
    const [left, top, w, h] = f.rect ?? [0, 0, width, height];
    out.push(0x21, 0xf9, 4, ((f.disposal ?? 0) << 2) | (f.transparent === undefined ? 0 : 1));
    u16(f.delayCs ?? 10);
    out.push(f.transparent ?? 0, 0, 0x2c);
    u16(left);
    u16(top);
    u16(w);
    u16(h);
    out.push(f.interlaced ? 0x40 : 0, 2);
    const rows = f.interlaced ? interlace(h) : [...Array(h).keys()];
    const indices = rows.flatMap((row) => f.pixels.slice(row * w, row * w + w));
    const codes = [4];
    indices.forEach((index, i) => {
      if (i && i % 2 === 0) codes.push(4);
      codes.push(index);
    });
    codes.push(5);
    const data: number[] = [];
    let buffer = 0;
    let bits = 0;
    for (const code of codes) {
      buffer |= code << bits;
      bits += 3;
      while (bits >= 8) {
        data.push(buffer & 255);
        buffer >>= 8;
        bits -= 8;
      }
    }
    if (bits) data.push(buffer);
    for (let i = 0; i < data.length; i += 255) out.push(Math.min(255, data.length - i), ...data.slice(i, i + 255));
    out.push(0);
  }
  out.push(0x3b);
  return new Uint8Array(out);
}

function interlace(h: number): number[] {
  const rows: number[] = [];
  for (const [start, step] of [[0, 8], [4, 8], [2, 4], [1, 2]]) for (let y = start!; y < h; y += step!) rows.push(y);
  return rows;
}

const fill = (n: number, index: number) => Array<number>(n).fill(index);
const pixel = (rgba: Uint8ClampedArray, width: number, x: number, y: number) => [...rgba.slice((y * width + x) * 4, (y * width + x) * 4 + 4)];
const makeFrame: FrameMaker = (rgba, width, height) => {
  const canvas = createCanvas(width, height);
  canvas.getContext("2d").putImageData(new ImageData(rgba, width, height), 0, 0);
  return canvas as never;
};

describe("decodeGif", () => {
  it("composites each frame over the last, honouring transparency and restore-to-background disposal", () => {
    const decoded = decodeGif(gif(4, 4, [
      { pixels: fill(16, RED), delayCs: 8 },
      { pixels: [BLUE, 0, 0, BLUE], rect: [2, 2, 2, 2], transparent: 0, disposal: 2, delayCs: 0 },
      { pixels: fill(1, BLUE), rect: [0, 0, 1, 1] },
    ]))!;

    expect(decoded.frames.map((f) => f.delayMs)).toEqual([80, 100, 100]);
    expect(pixel(decoded.frames[1]!.rgba, 4, 2, 2)).toEqual([0, 0, 255, 255]);
    expect(pixel(decoded.frames[1]!.rgba, 4, 3, 2)).toEqual([255, 0, 0, 255]);
    expect(pixel(decoded.frames[2]!.rgba, 4, 2, 2)).toEqual([0, 0, 0, 0]);
    expect(pixel(decoded.frames[2]!.rgba, 4, 0, 0)).toEqual([0, 0, 255, 255]);
    expect(pixel(decoded.frames[2]!.rgba, 4, 1, 1)).toEqual([255, 0, 0, 255]);
  });

  it("restores the previous frame under disposal 3 and puts interlaced rows in place", () => {
    const rows = Array.from({ length: 9 }, (_, y) => fill(2, y % 2 ? BLUE : RED)).flat();
    const decoded = decodeGif(gif(2, 9, [
      { pixels: rows, interlaced: true },
      { pixels: fill(18, 3), disposal: 3 },
      { pixels: fill(1, RED), rect: [0, 0, 1, 1] },
    ]))!;

    expect(Array.from({ length: 9 }, (_, y) => pixel(decoded.frames[0]!.rgba, 2, 0, y)[2])).toEqual([0, 255, 0, 255, 0, 255, 0, 255, 0]);
    expect(pixel(decoded.frames[1]!.rgba, 2, 1, 1)).toEqual([0, 255, 0, 255]);
    expect(pixel(decoded.frames[2]!.rgba, 2, 1, 1)).toEqual([0, 0, 255, 255]);
  });

  it("returns null for bytes that are not a GIF", () => {
    expect(decodeGif(new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0, 0, 0, 0, 0, 0, 0, 0, 0]))).toBeNull();
  });
});

describe("animated images", () => {
  const HASH = "ab".repeat(32);
  const bytes = gif(4, 4, [{ pixels: fill(16, RED), delayCs: 10 }, { pixels: fill(16, BLUE), delayCs: 30 }]);
  const animation = decodeAnimation(bytes, makeFrame)!;

  function render(wireframe: Wireframe, timeMs: number, animations?: Map<string, typeof animation>) {
    const records: ReplayRecord[] = [{ kind: "snapshot", timeMs: 1000, sessionId: "s", sequence: 0, body: { v: 1, ts: 1000, vp: [40, 40, 1], wf: [wireframe] } }];
    const still = createCanvas(4, 4);
    still.getContext("2d").fillStyle = "#00ff00";
    still.getContext("2d").fillRect(0, 0, 4, 4);
    const canvas = createCanvas(40, 40);
    const ctx = canvas.getContext("2d");
    renderAt(ctx as never, buildTimeline(records), timeMs, { touches: false, images: new Map([["still", still as never]]), animations });
    return [...ctx.getImageData(20, 20, 1, 1).data.slice(0, 3)];
  }

  it("draws the frame due at the recorded loop phase instead of the recorded frame", () => {
    const rock: Wireframe = { id: 1, k: "i", f: [0, 0, 40, 40], im: "still", ai: { h: HASH, st: 900 } };
    const animations = new Map([[HASH, animation]]);

    expect(render(rock, 1050, animations)).toEqual([0, 0, 255]);
    expect(render(rock, 1300, animations)).toEqual([255, 0, 0]);
    expect(render(rock, 1050)).toEqual([0, 255, 0]);
    expect(render({ ...rock, ai: { h: "cd".repeat(32) } }, 1050, animations)).toEqual([0, 255, 0]);
  });

  it("picks the frame by delay and loops forever, before the loop start too", () => {
    expect([0, 99, 100, 399, 400, -1].map((ms) => animationFrameIndex([100, 300], ms))).toEqual([0, 0, 1, 1, 0, 1]);
  });

  it("fetches from the store by hash before the app's URL, and only http(s) URLs", () => {
    expect(animationSources({ h: HASH, u: "https://example.org/a.gif" }, "/assets/{h}.gif")).toEqual([
      { url: `/assets/${HASH}.gif`, origin: "store" },
      { url: "https://example.org/a.gif", origin: "url" },
    ]);
    expect(animationSources({ h: "../../etc/passwd", u: "file:///a.gif" }, "/assets/{h}")).toEqual([]);
  });

  it("falls back to the URL when the store misses, and to the recorded frame when nothing decodes", async () => {
    const fetched: string[] = [];
    const fetchBytes = async (url: string) => {
      fetched.push(url);
      if (url.startsWith("/assets/")) throw new Error("404");
      return url.endsWith("still.png") ? new Uint8Array(16) : bytes;
    };

    const loaded = await loadAnimation({ h: HASH, u: "https://example.org/a.gif" }, fetchBytes, makeFrame, "/assets/{h}");
    const missing = await loadAnimation({ u: "https://example.org/still.png" }, fetchBytes, makeFrame);

    expect(loaded?.origin).toBe("url");
    expect(loaded?.animation.delaysMs).toEqual([100, 300]);
    expect(fetched).toEqual([`/assets/${HASH}`, "https://example.org/a.gif", "https://example.org/still.png"]);
    expect(missing).toBeNull();
  });

  it("lists each animated image a timeline shows once", () => {
    const wf = (id: number, h?: string): Wireframe => ({ id, k: "i", f: [0, 0, 4, 4], ...(h ? { ai: { h } } : {}) });
    const timeline = buildTimeline([
      { kind: "snapshot", timeMs: 1000, sessionId: "s", sequence: 0, body: { v: 1, ts: 1000, vp: [40, 40, 1], wf: [wf(1, HASH), wf(2, HASH), wf(3)] } },
    ]);

    expect(timelineAssets(timeline)).toEqual([{ h: HASH }]);
  });
});
