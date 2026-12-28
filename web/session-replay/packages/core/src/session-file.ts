import type { ReplayRecord } from "./types.js";

/** The `format` value that marks a static session file. */
export const SESSION_FILE_FORMAT = "otel-session-replay";
export const SESSION_FILE_VERSION = 1;

type KindCode = "s" | "m" | "r" | "c";
type WireframeKind = Exclude<ReplayRecord["kind"], "web">;
const CODE: Record<WireframeKind, KindCode> = { snapshot: "s", mutation: "m", resource: "r", click: "c" };
const KIND: Record<KindCode, WireframeKind> = { s: "snapshot", m: "mutation", r: "resource", c: "click" };

/** One record: milliseconds after `session.startMs`, kind, body as captured, then sequence and screen when known. */
export type SessionFileRecord = [offsetMs: number, kind: KindCode, body: unknown, sequence?: number | null, screen?: string];

/**
 * A static session file: one session's replay records, as captured, for hosting next to a web page.
 * Gzip it for transfer; the viewer reads both.
 */
export interface SessionFile {
  format: typeof SESSION_FILE_FORMAT;
  version: typeof SESSION_FILE_VERSION;
  session: { id: string; startMs: number; endMs: number };
  /** The allowlisted resource attributes of the app that recorded it, such as `service.name`. */
  resource?: Record<string, string | number | boolean>;
  records: SessionFileRecord[];
  /**
   * `session.replay.web` records: milliseconds after `session.startMs`, body, then sequence when known. They sit
   * apart from `records` so viewers that predate them, which reject unknown kind codes there, still play the file.
   */
  web?: SessionFileWebRecord[];
}

export type SessionFileWebRecord = [offsetMs: number, body: unknown, sequence?: number | null];

/** Resource attributes a session file keeps; everything else, such as user or host identifiers, is dropped. */
export const SESSION_FILE_RESOURCE_KEYS = [
  "service.name",
  "service.version",
  "os.name",
  "os.version",
  "device.model.identifier",
  "device.model.name",
  "telemetry.sdk.name",
  "telemetry.sdk.language",
  "telemetry.sdk.version",
] as const;

export function isSessionFile(value: unknown): value is SessionFile {
  return !!value && typeof value === "object" && (value as SessionFile).format === SESSION_FILE_FORMAT;
}

/** Packs one session's records into a session file. Bodies are copied unchanged, so masking stays as captured. */
export function toSessionFile(
  records: readonly ReplayRecord[],
  sessionId: string,
  resource: Record<string, unknown> = {},
): SessionFile {
  const own = records.filter((r) => r.sessionId === sessionId);
  if (!own.length) throw new Error(`no replay records for session ${sessionId}`);
  const timed = own.filter((r) => r.kind !== "resource");
  const startMs = Math.min(...timed.map((r) => r.timeMs));
  const endMs = Math.max(...timed.map((r) => r.timeMs));
  const kept: Record<string, string | number | boolean> = {};
  for (const key of SESSION_FILE_RESOURCE_KEYS) {
    const v = resource[key];
    if (typeof v === "string" || typeof v === "number" || typeof v === "boolean") kept[key] = v;
  }
  const sorted = own.slice().sort((a, b) => (a.sequence ?? 0) - (b.sequence ?? 0) || a.timeMs - b.timeMs);
  const web = sorted.filter((r) => r.kind === "web");
  return {
    format: SESSION_FILE_FORMAT,
    version: SESSION_FILE_VERSION,
    session: { id: sessionId, startMs, endMs },
    ...(Object.keys(kept).length ? { resource: kept } : {}),
    ...(web.length
      ? { web: web.map((r): SessionFileWebRecord => (r.sequence === undefined ? [Math.round(r.timeMs - startMs), r.body] : [Math.round(r.timeMs - startMs), r.body, r.sequence])) }
      : {}),
    records: sorted.flatMap((r) => {
      if (r.kind === "web") return [];
      const row: SessionFileRecord = [Math.round(r.timeMs - startMs), CODE[r.kind], r.body];
      if (r.sequence !== undefined || r.screen !== undefined) row.push(r.sequence ?? null);
      if (r.screen !== undefined) row.push(r.screen);
      return [row];
    }),
  };
}

/** Unpacks a session file into replay records. */
export function fromSessionFile(file: SessionFile): ReplayRecord[] {
  if (file.version !== SESSION_FILE_VERSION) throw new Error(`unsupported session file version ${file.version}`);
  const { id, startMs } = file.session;
  const records = file.records.map(([offset, code, body, sequence, screen]) => {
    const kind = KIND[code];
    if (!kind) throw new Error(`unknown record kind ${code}`);
    const timeMs = startMs + offset;
    return { kind, timeMs, sessionId: id, sequence: sequence ?? undefined, screen, body } as ReplayRecord;
  });
  for (const [offset, body, sequence] of file.web ?? []) {
    records.push({ kind: "web", timeMs: startMs + offset, sessionId: id, sequence: sequence ?? undefined, body } as ReplayRecord);
  }
  return records;
}
