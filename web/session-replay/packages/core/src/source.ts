import { parseOtlpJson, parseOtlpProtobuf } from "./otlp.js";
import { toReplayRecords } from "./records.js";
import { fromSessionFile, isSessionFile, type SessionFile } from "./session-file.js";
import type { ReplayRecord } from "./types.js";

/** Raw replay data: a session file, OTLP JSON or JSON Lines, or OTLP protobuf, any of them gzip-compressed. */
export type ReplayData = string | ArrayBuffer | ArrayBufferView | Blob | SessionFile | object;

export interface ReplayPageRequest {
  /** The session asked for, when the viewer was given one. */
  sessionId: string | undefined;
  /** The `next` cursor of the previous page, or `undefined` for the first page. */
  cursor: string | undefined;
  signal: AbortSignal;
}

export interface ReplayPage {
  /** Records already normalized, for example from your own backend's query. */
  records?: ReplayRecord[];
  /** Or raw data in any format `parseReplayData` reads. */
  data?: ReplayData;
  /** The cursor for the next page, or `null`/absent when this was the last. */
  next?: string | null;
}

/**
 * Loads a session a page at a time, for example from Loki or another OTLP log store queried by
 * `session.id`. The viewer plays the first page as soon as it arrives and appends the rest.
 */
export type ReplayLoader = (request: ReplayPageRequest) => Promise<ReplayPage>;

/** Anything the viewer can play. A string or `URL` is fetched. */
export type ReplaySource = string | URL | Blob | ArrayBuffer | ArrayBufferView | ReplayRecord[] | SessionFile | ReplayLoader;

function isGzip(bytes: Uint8Array): boolean {
  return bytes.length > 2 && bytes[0] === 0x1f && bytes[1] === 0x8b;
}

async function gunzip(bytes: Uint8Array): Promise<Uint8Array> {
  if (typeof DecompressionStream === "undefined") throw new Error("gzip data needs DecompressionStream, which this runtime lacks");
  const stream = new Blob([bytes as BlobPart]).stream().pipeThrough(new DecompressionStream("gzip"));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

function firstNonSpace(bytes: Uint8Array): number | undefined {
  for (const b of bytes) if (b !== 0x20 && b !== 0x0a && b !== 0x0d && b !== 0x09 && b !== 0xef && b !== 0xbb && b !== 0xbf) return b;
  return undefined;
}

function recordsFromText(text: string): ReplayRecord[] {
  const trimmed = text.trim();
  if (trimmed.startsWith("{")) {
    let value: unknown;
    try {
      value = JSON.parse(trimmed);
    } catch {
      value = undefined;
    }
    if (isSessionFile(value)) return fromSessionFile(value);
  }
  return toReplayRecords(parseOtlpJson(trimmed));
}

/** Parses replay data of any supported format, sniffing gzip, JSON and protobuf from its bytes. */
export async function parseReplayData(data: ReplayData): Promise<ReplayRecord[]> {
  if (typeof data === "string") return recordsFromText(data);
  if (typeof Blob !== "undefined" && data instanceof Blob) return parseReplayData(new Uint8Array(await data.arrayBuffer()));
  if (data instanceof ArrayBuffer || ArrayBuffer.isView(data)) {
    let bytes = data instanceof ArrayBuffer ? new Uint8Array(data) : new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
    if (isGzip(bytes)) bytes = await gunzip(bytes);
    const first = firstNonSpace(bytes);
    if (first === 0x7b || first === 0x5b) return recordsFromText(new TextDecoder().decode(bytes));
    return toReplayRecords(parseOtlpProtobuf(bytes, { delimited: bytes[0] !== 0x0a }));
  }
  if (isSessionFile(data)) return fromSessionFile(data);
  return recordsFromText(JSON.stringify(data));
}

/** Fetches a URL and parses what it returns. */
export async function fetchReplayData(url: string | URL, init: RequestInit = {}): Promise<ReplayRecord[]> {
  const response = await fetch(url, init);
  if (!response.ok) throw new Error(`fetching ${String(url)} failed: HTTP ${response.status}`);
  return parseReplayData(new Uint8Array(await response.arrayBuffer()));
}

export function isReplayLoader(source: unknown): source is ReplayLoader {
  return typeof source === "function";
}

/**
 * Reads a source page by page, calling `onPage` with each page's records. A plain source is one page.
 * Resolves once the last page has been delivered, and stops when `signal` aborts.
 */
export async function readReplaySource(
  source: ReplaySource,
  onPage: (records: ReplayRecord[]) => void,
  options: { sessionId?: string | undefined; signal?: AbortSignal; fetchInit?: RequestInit } = {},
): Promise<void> {
  const signal = options.signal ?? new AbortController().signal;
  if (isReplayLoader(source)) {
    let cursor: string | undefined;
    for (;;) {
      const page = await source({ sessionId: options.sessionId, cursor, signal });
      if (signal.aborted) return;
      const records = page.records ?? (page.data !== undefined ? await parseReplayData(page.data) : []);
      if (signal.aborted) return;
      onPage(records);
      if (!page.next) return;
      cursor = page.next;
    }
  }
  let records: ReplayRecord[];
  if (typeof source === "string" || source instanceof URL) records = await fetchReplayData(source, { ...options.fetchInit, signal });
  else if (Array.isArray(source)) records = source;
  else records = await parseReplayData(source);
  if (!signal.aborted) onPage(records);
}
