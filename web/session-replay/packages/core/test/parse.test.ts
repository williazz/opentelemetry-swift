import { gzipSync } from "node:zlib";
import { describe, expect, it } from "vitest";
import { parseOtlpJson, parseOtlpProtobuf } from "../src/otlp.js";
import { listSessions, toReplayRecords } from "../src/records.js";
import { fromSessionFile, toSessionFile } from "../src/session-file.js";
import { parseReplayData, readReplaySource, type ReplayLoader } from "../src/source.js";
import { buildTimeline } from "../src/timeline.js";
import { fixtureBytes, fixtureText, toSecondGeneration } from "./helpers.js";

const otlpJsonl = fixtureText("otlp/replay-lab-app-replay.otlp.jsonl.gz");
const otlpJsonlV2 = fixtureText("otlp/replay-lab-session-replay.otlp.jsonl.gz");

describe("real Replay Lab exports", () => {
  it("reads the first generation (app.replay.*) from OTLP JSON Lines", () => {
    const records = toReplayRecords(parseOtlpJson(otlpJsonl));
    const kinds = Object.groupBy(records, (r) => r.kind);
    expect([kinds.snapshot?.length, kinds.mutation?.length, kinds.resource?.length]).toEqual([4, 126, 25]);
    const sessions = listSessions(records);
    expect(sessions.map((s) => s.id)).toEqual(["96649EF9-54DC-4FE0-B6FD-FD1172F9869F"]);
    const t = buildTimeline(records);
    expect(t.frames).toHaveLength(130);
    expect(t.gaps).toEqual([]);
    expect(new Set(t.frames.map((f) => f.screen))).toContain("AnimationViewController");
  });

  it("reads the second generation (session.replay.*) to the same records", () => {
    const first = toReplayRecords(parseOtlpJson(otlpJsonl));
    const second = toReplayRecords(parseOtlpJson(toSecondGeneration(otlpJsonl)));
    expect(otlpJsonl).toContain('"app.replay.snapshot"');
    expect(toSecondGeneration(otlpJsonl)).not.toContain('"app.replay.');
    expect(second).toEqual(first);
  });

  it("reads the second generation (session.replay.* and app.screen.click) from a real export", () => {
    const records = toReplayRecords(parseOtlpJson(otlpJsonlV2));
    expect(otlpJsonlV2).not.toContain('"app.replay.');
    const kinds = Object.groupBy(records, (r) => r.kind);
    expect([kinds.snapshot?.length, kinds.mutation?.length, kinds.resource?.length, kinds.click?.length]).toEqual([5, 116, 25, 11]);
    const t = buildTimeline(records);
    expect([t.frames.length, t.gaps]).toEqual([121, []]);
    const clicks = kinds.click!.map((c) => c.timeMs);
    const marked = t.touches.filter((x) => clicks.some((c) => Math.abs(c - x.timeMs) <= 150));
    expect(marked.length).toBeGreaterThan(0);
    expect(t.touches.every((x) => x.x <= t.frames[0]!.viewport.width && x.y <= t.frames[0]!.viewport.height)).toBe(true);
  });

  it("reads a length-delimited OTLP protobuf stream the same as its JSON twin", async () => {
    const proto = fixtureBytes("otlp/replay-lab-masked-app-replay.otlp.pb.gz");
    const records = toReplayRecords(parseOtlpProtobuf(proto, { delimited: true }));
    expect(records).toHaveLength(128);
    expect(records.every((r) => r.sessionId === "8760FB12-2FD8-4C8F-87B5-59EBD5E5B4A5")).toBe(true);
    const masked = records.flatMap((r) => (r.kind === "snapshot" ? r.body.wf : [])).filter((w) => w.t);
    expect(masked.length).toBeGreaterThan(0);
    expect(masked.every((w) => w.t!.v === undefined)).toBe(true);
    expect(await parseReplayData(gzipSync(proto))).toEqual(records);
  });
});

describe("session files", () => {
  const records = toReplayRecords(parseOtlpJson(otlpJsonl));
  const id = records[0]!.sessionId;

  it("round-trips a session with bodies unchanged and keeps only allowlisted resource attributes", () => {
    const file = toSessionFile(records, id, { "service.name": "HackerNewsDemo", "device.id": "secret", "user.hash": "x" });
    expect(file.resource).toEqual({ "service.name": "HackerNewsDemo" });
    const back = fromSessionFile(JSON.parse(JSON.stringify(file)));
    expect(buildTimeline(back).frames).toEqual(buildTimeline(records).frames);
  });

  it("sniffs a gzipped session file, a plain one and OTLP JSON", async () => {
    const json = JSON.stringify(toSessionFile(records, id));
    const fromGzip = await parseReplayData(gzipSync(json));
    expect(fromGzip).toEqual(await parseReplayData(json));
    expect(buildTimeline(fromGzip).frames.length).toBe(130);
    expect(buildTimeline(await parseReplayData(new TextEncoder().encode(otlpJsonl))).frames.length).toBe(130);
  });

  it("matches the committed fixture exported by the CLI", async () => {
    const fixture = await parseReplayData(fixtureBytes("replay-lab.session.json.gz"));
    const v2 = toReplayRecords(parseOtlpJson(otlpJsonlV2));
    expect(buildTimeline(fixture).frames).toEqual(buildTimeline(v2).frames);
    expect(buildTimeline(fixture).touches).toEqual(buildTimeline(v2).touches);
  });

  it("keeps the masked fixture masked: no text value anywhere", async () => {
    const masked = await parseReplayData(fixtureBytes("replay-lab-masked.session.json.gz"));
    const texts = buildTimeline(masked).frames.flatMap((f) => f.wireframes).filter((w) => w.t);
    expect(texts.length).toBeGreaterThan(0);
    expect(texts.filter((w) => w.t!.v !== undefined)).toEqual([]);
    expect(masked.some((r) => r.kind === "resource")).toBe(false);
  });
});

describe("readReplaySource", () => {
  it("pages through a loader until it returns no cursor", async () => {
    const records = toReplayRecords(parseOtlpJson(otlpJsonl));
    const requests: (string | undefined)[] = [];
    const loader: ReplayLoader = async ({ cursor, sessionId }) => {
      requests.push(`${sessionId}:${cursor}`);
      const start = Number(cursor ?? 0);
      return { records: records.slice(start, start + 50), next: start + 50 < records.length ? String(start + 50) : null };
    };
    const pages: number[] = [];
    await readReplaySource(loader, (page) => pages.push(page.length), { sessionId: "abc" });
    expect(pages).toEqual([50, 50, 50, 5]);
    expect(requests).toEqual(["abc:undefined", "abc:50", "abc:100", "abc:150"]);
  });
});
