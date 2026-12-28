import { describe, expect, it } from "vitest";
import { PlaybackClock } from "../src/clock.js";

function fakeClock(loop = false) {
  let wall = 0;
  const clock = new PlaybackClock({ startMs: 1000, endMs: 2000, now: () => wall, loop });
  return { clock, advance: (ms: number) => (wall += ms) };
}

describe("PlaybackClock", () => {
  it("advances only while playing, scaled by playbackRate", () => {
    const { clock, advance } = fakeClock();
    advance(100);
    expect(clock.time()).toBe(1000);
    clock.play();
    advance(100);
    clock.playbackRate = 2;
    advance(100);
    expect(clock.time()).toBe(1300);
    clock.pause();
    advance(500);
    expect(clock.time()).toBe(1300);
  });

  it("stops at the end, reports ended, and restarts from the beginning on play", () => {
    const { clock, advance } = fakeClock();
    clock.play();
    advance(5000);
    expect([clock.time(), clock.playing, clock.ended]).toEqual([2000, false, true]);
    clock.play();
    expect([clock.time(), clock.ended]).toEqual([1000, false]);
  });

  it("wraps around when looping", () => {
    const { clock, advance } = fakeClock(true);
    clock.play();
    advance(1250);
    expect([clock.time(), clock.playing]).toEqual([1250, true]);
  });

  it("clamps seeks to the session and rejects a non-positive rate", () => {
    const { clock } = fakeClock();
    clock.seek(50);
    expect(clock.time()).toBe(1000);
    clock.seek(5000);
    expect(clock.time()).toBe(2000);
    expect(() => (clock.playbackRate = 0)).toThrow(RangeError);
  });
});
