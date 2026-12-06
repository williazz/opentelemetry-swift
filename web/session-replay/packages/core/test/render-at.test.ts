import { createCanvas } from "@napi-rs/canvas";
import { describe, expect, it } from "vitest";
import { renderAt } from "../src/render.js";
import { parseReplayData } from "../src/source.js";
import { buildTimeline } from "../src/timeline.js";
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
});
