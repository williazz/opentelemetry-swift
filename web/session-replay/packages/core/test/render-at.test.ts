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

  it("plays declared animations, rotation and springs included", () => {
    const records: ReplayRecord[] = [
      {
        kind: "snapshot",
        timeMs: 0,
        sessionId: "s",
        sequence: 0,
        body: {
          v: 1,
          ts: 0,
          vp: [100, 100, 1],
          wf: [{ id: 1, k: "s", f: [30, 30, 40, 40], bg: "000000" }],
          an: [
            { id: 1, kp: "transform.rotation", b: 0, d: 1000, from: 0, to: Math.PI / 2 },
            { id: 1, kp: "transform.scale", b: 1000, d: 1000, from: 0.5, to: 1, sp: [1, 100, 10, 0] },
          ],
        },
      },
      { kind: "mutation", timeMs: 3000, sessionId: "s", sequence: 1, body: { v: 1, ts: 3000 } },
    ];
    const t = buildTimeline(records);
    const dark = (timeMs: number, x: number, y: number) => {
      const canvas = createCanvas(100, 100);
      const ctx = canvas.getContext("2d");
      renderAt(ctx as never, t, timeMs, { touches: false });
      return ctx.getImageData(x, y, 1, 1).data[0]! < 128;
    };
    expect([dark(0, 32, 32), dark(0, 50, 24)]).toEqual([true, false]);
    expect([dark(500, 32, 32), dark(500, 50, 24)]).toEqual([false, true]);
    expect(dark(1363, 70, 50)).toBe(true);
    expect(dark(2500, 70, 50)).toBe(false);
  });
});
