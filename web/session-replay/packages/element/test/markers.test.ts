import { buildTimeline, type ReplayRecord } from "@otel-session-replay/core";
import { expect, it } from "vitest";
import { replayMarkers } from "../src/element.js";

const frame = (sequence: number, timeMs: number, scr: string, tch?: [number, 0 | 1 | 2, number, number][]): ReplayRecord => ({
  kind: sequence === 0 ? "snapshot" : "mutation",
  timeMs,
  sessionId: "s",
  sequence,
  body: sequence === 0 ? { v: 1, ts: timeMs, vp: [100, 100, 1], wf: [], scr, tch } : { v: 1, ts: timeMs, scr, tch },
}) as ReplayRecord;

it("marks taps, new screens and lost records, in seconds from the first frame", () => {
  const timeline = buildTimeline([
    frame(0, 1000, "Home", [[1200, 0, 5, 5], [1250, 1, 6, 6], [1300, 2, 7, 7]]),
    frame(1, 2000, "Home"),
    frame(2, 3000, "Detail"),
    frame(6, 5000, "Detail"),
    { kind: "click", timeMs: 4000, sessionId: "s", body: { x: 50, y: 50 } },
  ]);
  expect(replayMarkers(timeline)).toEqual([
    { kind: "tap", time: 0.2, label: "Tap" },
    { kind: "navigation", time: 2, label: "Detail" },
    { kind: "tap", time: 3, label: "Tap" },
    { kind: "error", time: 4, label: "3 records lost" },
  ]);
});
