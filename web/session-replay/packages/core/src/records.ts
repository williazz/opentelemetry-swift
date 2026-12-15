import type { OtlpLogRecord } from "./otlp.js";
import type { ReplayRecord, ReplayRecordKind, SessionSummary } from "./types.js";

/** The wireframe body version this package reads. */
export const WIREFRAME_VERSION = 1;

/** The `session.replay.web` body version this package reads, format `rrweb`. */
export const WEB_VERSION = 1;

/** Event-name prefixes, newest first. `app.replay.*` is the first generation, before the rename to `session.replay.*`. */
export const REPLAY_NAMESPACES = ["session.replay", "app.replay"] as const;

/** The click events replay reads touches from, from the client-side semantic conventions. */
export const CLICK_EVENTS = ["app.screen.click", "app.widget.click"] as const;

const KINDS: Record<string, ReplayRecordKind> = {};
for (const ns of REPLAY_NAMESPACES) {
  KINDS[`${ns}.snapshot`] = "snapshot";
  KINDS[`${ns}.mutation`] = "mutation";
  KINDS[`${ns}.resource`] = "resource";
}
KINDS["session.replay.web"] = "web";
for (const name of CLICK_EVENTS) KINDS[name] = "click";

/** Returns the replay record kind of an event name, or `undefined` when it isn't a replay event. */
export function replayKind(eventName: string | undefined): ReplayRecordKind | undefined {
  return eventName ? KINDS[eventName] : undefined;
}

function attribute(attributes: Record<string, unknown>, suffix: string): unknown {
  for (const ns of REPLAY_NAMESPACES) {
    const value = attributes[`${ns}.${suffix}`];
    if (value !== undefined) return value;
  }
  return undefined;
}

function bodyObject(body: unknown): Record<string, unknown> | undefined {
  if (typeof body === "string") {
    try {
      const parsed = JSON.parse(body);
      return parsed && typeof parsed === "object" ? parsed : undefined;
    } catch {
      return undefined;
    }
  }
  return body && typeof body === "object" && !(body instanceof Uint8Array) ? (body as Record<string, unknown>) : undefined;
}

function nanosToMs(nanos: bigint): number {
  return Number(nanos / 1_000_000n);
}

/**
 * Picks the session replay records out of OTLP log records and normalizes both event-name generations.
 * Records of another wireframe version or format, and records without `session.id`, are skipped.
 */
export function toReplayRecords(logs: Iterable<OtlpLogRecord>): ReplayRecord[] {
  const out: ReplayRecord[] = [];
  for (const log of logs) {
    const kind = replayKind(log.eventName);
    if (!kind) continue;
    const sessionId = log.attributes["session.id"];
    if (typeof sessionId !== "string" || !sessionId) continue;
    const timeMs = nanosToMs(log.timeUnixNano || log.observedTimeUnixNano);
    const screenAttr = log.attributes["app.screen.name"];
    const screen = typeof screenAttr === "string" ? screenAttr : undefined;
    if (kind === "click") {
      const x = Number(log.attributes["app.screen.coordinate.x"]);
      const y = Number(log.attributes["app.screen.coordinate.y"]);
      if (!Number.isFinite(x) || !Number.isFinite(y)) continue;
      const widget = log.attributes["app.widget.id"];
      out.push({
        kind,
        timeMs,
        sessionId,
        screen,
        body: typeof widget === "string" ? { x, y, widget } : { x, y },
      });
      continue;
    }
    const format = attribute(log.attributes, "format");
    if (kind === "web" ? format !== "rrweb" : format !== undefined && format !== "wireframe") continue;
    const body = bodyObject(log.body);
    if (!body || body.v !== (kind === "web" ? WEB_VERSION : WIREFRAME_VERSION)) continue;
    const seq = attribute(log.attributes, "sequence");
    out.push({
      kind,
      timeMs: kind === "resource" ? timeMs : typeof body.ts === "number" ? body.ts : timeMs,
      sessionId,
      sequence: typeof seq === "number" ? seq : undefined,
      screen,
      body,
    } as unknown as ReplayRecord);
  }
  return out;
}

/** Lists the sessions in a set of records, earliest first. */
export function listSessions(records: Iterable<ReplayRecord>): SessionSummary[] {
  const byId = new Map<string, SessionSummary>();
  for (const r of records) {
    let s = byId.get(r.sessionId);
    if (!s) byId.set(r.sessionId, (s = { id: r.sessionId, records: 0, startMs: Infinity, endMs: -Infinity }));
    s.records += 1;
    if (r.kind !== "resource") {
      s.startMs = Math.min(s.startMs, r.timeMs);
      s.endMs = Math.max(s.endMs, r.timeMs);
    }
  }
  return [...byId.values()].sort((a, b) => a.startMs - b.startMs);
}
