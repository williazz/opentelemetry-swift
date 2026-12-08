import { describe, expect, it } from "vitest";
import { toReplayRecords } from "../src/records.js";
import { fromSessionFile, toSessionFile } from "../src/session-file.js";
import { buildTimeline } from "../src/timeline.js";
import type { OtlpLogRecord } from "../src/otlp.js";
import type { ReplayRecord } from "../src/types.js";
import { webViewInsetsAt, webViewLayers, withSafeAreaInsets } from "../src/web.js";

const T0 = 1_700_000_000_000;
const SESSION = "s-1";
const PLACEHOLDER = { id: 83, k: "p" as const, f: [0, 100, 390, 700] as [number, number, number, number], lb: "web" };

function log(eventName: string, body: unknown, attributes: Record<string, unknown>, timeMs: number): OtlpLogRecord {
  return {
    eventName,
    timeUnixNano: BigInt(timeMs) * 1_000_000n,
    observedTimeUnixNano: 0n,
    attributes: { "session.id": SESSION, ...attributes },
    body: JSON.stringify(body),
  } as OtlpLogRecord;
}

function snapshot(sequence: number, timeMs: number) {
  return log(
    "session.replay.snapshot",
    { v: 1, ts: timeMs, vp: [390, 844, 3], wf: [{ id: 1, k: "s", f: [0, 0, 390, 844], bg: "FFFFFF" }, PLACEHOLDER] },
    { "session.replay.format": "wireframe", "session.replay.version": 1, "session.replay.sequence": sequence },
    timeMs,
  );
}

function web(sequence: number, body: Record<string, unknown>, timeMs: number) {
  return log("session.replay.web", { v: 1, ts: timeMs, wv: 83, ...body }, {
    "session.replay.format": "rrweb",
    "session.replay.version": 1,
    "session.replay.sequence": sequence,
  }, timeMs);
}

const meta = { type: 4, timestamp: T0 + 100, data: { href: "https://example.com/", width: 390, height: 700 } };
const full = { type: 2, timestamp: T0 + 101, data: { node: { type: 0, childNodes: [], id: 1 }, initialOffset: { top: 0, left: 0 } } };
const scroll = { type: 3, timestamp: T0 + 900, data: { source: 3, id: 1, x: 0, y: 40 } };

describe("session.replay.web", () => {
  it("joins chunks in their own sequence, keeps the wireframe sequence free of gaps, and reads insets", () => {
    const text = JSON.stringify([meta, full]);
    const half = Math.floor(text.length / 2);
    const records = toReplayRecords([
      snapshot(0, T0),
      web(0, { in: [100, 0, 34, 0], ck: [0, 2], ep: text.slice(0, half) }, T0 + 100),
      web(1, { in: [100, 0, 34, 0], ck: [1, 2], ep: text.slice(half) }, T0 + 100),
      snapshot(1, T0 + 500),
      web(2, { in: [0, 0, 0, 0], ev: [scroll] }, T0 + 900),
    ]);

    const timeline = buildTimeline(records);

    expect(timeline.gaps).toEqual([]);
    expect(timeline.frames).toHaveLength(2);
    const stream = timeline.webViews?.get(83);
    expect(stream?.events.map((e) => e.type)).toEqual([4, 2, 3]);
    expect(stream?.gaps).toEqual([]);
    expect(webViewInsetsAt(stream!, T0 + 500)).toEqual([100, 0, 34, 0]);
    expect(webViewInsetsAt(stream!, T0 + 1000)).toEqual([0, 0, 0, 0]);
  });

  it("drops a chunk run broken by a lost record and reports the gap", () => {
    const text = JSON.stringify([meta, full]);
    const records = toReplayRecords([
      snapshot(0, T0),
      web(0, { ck: [0, 3], ep: text.slice(0, 10) }, T0 + 100),
      web(2, { ck: [2, 3], ep: text.slice(20) }, T0 + 100),
      web(3, { ev: [scroll] }, T0 + 900),
    ]);

    const stream = buildTimeline(records).webViews?.get(83);

    expect(stream?.events.map((e) => e.type)).toEqual([3]);
    expect(stream?.gaps).toEqual([[0, 2]]);
  });

  it("skips records of another format or version", () => {
    const records = toReplayRecords([
      log("session.replay.web", { v: 1, ts: T0, wv: 83, ev: [meta] }, { "session.replay.format": "wireframe" }, T0),
      log("session.replay.web", { v: 2, ts: T0, wv: 83, ev: [meta] }, { "session.replay.format": "rrweb" }, T0),
    ]);
    expect(records).toEqual([]);
  });

  it("layers only placeholders whose page has a full snapshot by then, in paint order", () => {
    const timeline = buildTimeline(toReplayRecords([snapshot(0, T0), web(0, { ev: [meta, full] }, T0 + 100)]));
    const wireframes = timeline.frames[0]!.wireframes;

    expect(webViewLayers(timeline, wireframes, T0 + 50)).toEqual([]);
    const layers = webViewLayers(timeline, wireframes, T0 + 200);
    expect(layers.map((l) => [l.index, l.wireframe.id])).toEqual([[1, 83]]);
  });

  it("keeps web records apart in a session file, so earlier viewers still read its records", () => {
    const records: ReplayRecord[] = toReplayRecords([snapshot(0, T0), web(0, { ev: [meta, full] }, T0 + 100)]);

    const file = toSessionFile(records, SESSION);

    expect(file.records.map((r) => r[1])).toEqual(["s"]);
    expect(file.web).toHaveLength(1);
    const back = buildTimeline(fromSessionFile(JSON.parse(JSON.stringify(file))));
    expect(back.webViews?.get(83)?.events).toHaveLength(2);
  });
});

describe("withSafeAreaInsets", () => {
  const style = (css: string, timestamp: number) => ({
    type: 2,
    timestamp,
    data: { node: { type: 2, tagName: "style", attributes: { _cssText: css }, childNodes: [] } },
  });
  const safeArea = (top: number, bottom: number, timestamp: number) => ({
    type: 5,
    timestamp,
    data: { tag: "otel.safe-area", payload: { top, right: 0, bottom, left: 0 } },
  });
  const cssOf = (event: { data?: unknown }) =>
    (event.data as { node: { attributes: { _cssText: string } } }).node.attributes._cssText;

  it("replaces safe-area env() with the first reported insets in events before the report", () => {
    const out = withSafeAreaInsets([
      style("body{padding-top:env(safe-area-inset-top);padding-bottom:env( safe-area-inset-bottom , 8px)}", 1),
      safeArea(62, 34, 2),
    ]);

    expect(cssOf(out[0]!)).toBe("body{padding-top:62px;padding-bottom:34px}");
  });

  it("gives each page the last report it sent, not an earlier page's", () => {
    const meta = (timestamp: number) => ({ type: 4, timestamp, data: { href: "", width: 390, height: 844 } });
    const out = withSafeAreaInsets([
      meta(1),
      safeArea(0, 0, 2),
      meta(3),
      style("a{margin-top:env(safe-area-inset-top, calc(1px + 2px))}", 4),
      safeArea(0, 0, 5),
      safeArea(62, 34, 6),
      meta(7),
      style("b{margin-top:env(safe-area-inset-top)}", 8),
    ]);

    expect(cssOf(out[3]!)).toBe("a{margin-top:62px}");
    expect(cssOf(out[7]!)).toBe("b{margin-top:62px}");
  });

  it("leaves events unchanged when the page reported no safe area", () => {
    const events = [style("body{padding-top:env(safe-area-inset-top)}", 1)];

    expect(withSafeAreaInsets(events)).toEqual(events);
  });
});
