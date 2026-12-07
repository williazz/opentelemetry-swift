import { describe, expect, it } from "vitest";
import { declaredAnimator } from "../src/animation.js";
import { criticalSpring, dragPaths, dragPosition, rigidGroup, tapTimes, tapTransitionAnimator, touchScrollAnimator } from "../src/motion.js";
import { buildTimeline } from "../src/timeline.js";
import { playbackStateAt } from "../src/tween.js";
import type { Frame, ReplayRecord, TouchSample, Wireframe } from "../src/types.js";

const row = (id: number, y: number, extra: Partial<Wireframe> = {}): Wireframe => ({ id, k: "s", f: [0, y, 100, 40], ...extra });
const frame = (timeMs: number, wireframes: Wireframe[]): Frame => ({
  timeMs, kind: "snapshot", sequence: 0, viewport: { width: 100, height: 400, scale: 1 }, screen: null, wireframes,
});
const rows = (offset: number, ids: number[]) => ids.map((id) => row(id, id * 50 + offset));

describe("rigidGroup", () => {
  it("finds the wireframes that move together and the rows entering and leaving with them", () => {
    const header = row(0, 0, { f: [0, 0, 100, 40] });
    const group = rigidGroup(frame(0, [header, ...rows(0, [1, 2, 3, 4, 5, 6])]), frame(100, [header, ...rows(-100, [3, 4, 5, 6, 7, 8])]))!;
    expect([...group.ids]).toEqual([3, 4, 5, 6]);
    expect(group.dy).toBe(-100);
    expect([...group.entering]).toEqual([7, 8]);
    expect([...group.leaving]).toEqual([1, 2]);
  });

  it("needs three wireframes moving alike", () => {
    expect(rigidGroup(frame(0, rows(0, [1, 2])), frame(100, rows(-30, [1, 2])))).toBeNull();
    const group = rigidGroup(frame(0, rows(0, [2, 3, 4, 5])), frame(100, rows(-50, [2, 3, 4, 5, 6])))!;
    expect([...group.ids]).toEqual([2, 3, 4, 5]);
    expect([...group.entering]).toEqual([6]);
  });

  it("marks rows that scroll out as leaving", () => {
    const group = rigidGroup(frame(0, rows(0, [1, 2, 3, 4])), frame(100, rows(-50, [2, 3, 4])))!;
    expect([...group.leaving]).toEqual([1]);
  });
});

describe("dragPosition", () => {
  const touches = [[0, 0, 50, 500], [50, 1, 50, 450], [100, 2, 50, 400]].map(([timeMs, phase, x, y]) => ({ timeMs: timeMs!, phase: phase as 0 | 1 | 2, x: x!, y: y! }));
  const [path] = dragPaths(touches, "y");

  it("follows the finger while it is down", () => {
    expect(path!.releaseVelocity).toBeCloseTo(-1);
    expect([0, 25, 100].map((ms) => dragPosition(path!, ms))).toEqual([500, 475, 400]);
  });

  it("decelerates from the release velocity at UIScrollView's rate after lift-off", () => {
    const glide = -1 / -Math.log(0.998);
    expect(dragPosition(path!, 100 + 1000)).toBeCloseTo(400 + glide * (1 - Math.pow(0.998, 1000)));
    expect(dragPosition(path!, 100 + 100000)).toBeCloseTo(dragPosition(path!, 100 + 3000));
  });
});

describe("touchScrollAnimator", () => {
  const record = (timeMs: number, offset: number, tch?: TouchSample[]): ReplayRecord => ({
    kind: "snapshot", timeMs, sessionId: "s", sequence: timeMs,
    body: { v: 1, ts: timeMs, vp: [100, 400, 1], wf: rows(offset, [1, 2, 3, 4]), ...(tch ? { tch } : {}) },
  });
  const drag: TouchSample[] = [[0, 0, 50, 300], [50, 1, 50, 250], [100, 2, 50, 200]];
  const glide = (-1 * (Math.pow(0.998, 300) - 1)) / Math.log(0.998);
  const landing = Math.round(-100 + glide);
  const withTouches = buildTimeline([record(0, 0, drag), record(400, landing)]);
  const without = buildTimeline([record(0, 0), record(400, landing)]);
  const y = (t: ReturnType<typeof buildTimeline>, ms: number, animators = [touchScrollAnimator, declaredAnimator]) =>
    playbackStateAt(t, ms, { animators })!.wireframes[0]!.f[1];

  it("moves content 1:1 with the finger, then glides onto the captured offset", () => {
    expect(y(withTouches, 0)).toBe(50);
    expect(y(withTouches, 50)).toBeCloseTo(0, 0);
    expect(y(withTouches, 100)).toBeCloseTo(-50, 0);
    expect(y(withTouches, 250)).toBeLessThan(y(without, 250, [declaredAnimator]));
    expect(y(withTouches, 400)).toBe(50 + landing);
  });

  it("matches the plain tween when no drag explains the move", () => {
    for (const ms of [100, 200, 300]) expect(y(without, ms)).toBe(y(without, ms, [declaredAnimator]));
  });
});

describe("tapTransitionAnimator", () => {
  const push = (timeMs: number, offset: number, tch?: TouchSample[]): ReplayRecord => ({
    kind: "snapshot", timeMs, sessionId: "s", sequence: timeMs,
    body: { v: 1, ts: timeMs, vp: [100, 400, 1], wf: [0, 1, 2].map((i) => ({ id: i + 1, k: "s", f: [offset, i * 50, 100, 40] })), ...(tch ? { tch } : {}) },
  });
  const tap: TouchSample[] = [[1000, 0, 50, 50], [1060, 2, 50, 50]];
  const animators = [tapTransitionAnimator, declaredAnimator];
  const x = (t: ReturnType<typeof buildTimeline>, ms: number, with_ = animators) => playbackStateAt(t, ms, { animators: with_ })!.wireframes[0]!.f[0];

  it("finds taps and leaves out drags", () => {
    const touches = [[0, 0, 0, 0], [50, 2, 3, 0], [100, 0, 0, 0], [200, 2, 0, 80]].map(([timeMs, phase, x, y]) => ({ timeMs: timeMs!, phase: phase as 0 | 1 | 2, x: x!, y: y! }));
    expect(tapTimes(touches)).toEqual([50]);
  });

  it("holds the screen until the tap, then follows UIKit's spring through each captured frame", () => {
    const t = buildTimeline([push(700, 0, tap), push(1160, -100 * criticalSpring(100)), push(1460, -100)]);
    expect(x(t, 1000)).toBe(0);
    expect(x(t, 1060)).toBe(0);
    expect(x(t, 1110)).toBeCloseTo(-100 * criticalSpring(50));
    expect(x(t, 1160)).toBeCloseTo(-100 * criticalSpring(100));
    const [mid, settled] = [criticalSpring(100), criticalSpring(400)];
    expect(x(t, 1310)).toBeCloseTo(-100 * mid - 100 * (1 - mid) * ((criticalSpring(250) - mid) / (settled - mid)));
    expect(x(t, 1460)).toBe(-100);
  });

  it("leaves the blend alone when the response comes too late to time", () => {
    const t = buildTimeline([push(900, 0, tap), push(2000, -100)]);
    for (const ms of [1500, 1800]) expect(x(t, ms)).toBe(x(t, ms, [declaredAnimator]));
  });

  it("leaves the blend alone after a record that came soon after the tap but before a late change", () => {
    const t = buildTimeline([push(900, 0, tap), push(1100, 0), push(2000, -100)]);
    for (const ms of [1200, 1500, 1800]) expect(x(t, ms)).toBe(x(t, ms, [declaredAnimator]));
  });
});
