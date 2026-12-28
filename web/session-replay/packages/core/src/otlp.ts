/** A log record from an OTLP export, with attribute values decoded to plain JavaScript. */
export interface OtlpLogRecord {
  timeUnixNano: bigint;
  observedTimeUnixNano: bigint;
  eventName: string | undefined;
  attributes: Record<string, unknown>;
  body: unknown;
  resource: Record<string, unknown>;
  scope: string | undefined;
}

type JsonAnyValue = {
  stringValue?: string;
  boolValue?: boolean;
  intValue?: string | number;
  doubleValue?: number | string;
  arrayValue?: { values?: JsonAnyValue[] };
  kvlistValue?: { values?: JsonKeyValue[] };
  bytesValue?: string;
};
type JsonKeyValue = { key: string; value?: JsonAnyValue };

function jsonAnyValue(value: JsonAnyValue | undefined): unknown {
  if (!value) return undefined;
  if (value.stringValue !== undefined) return value.stringValue;
  if (value.boolValue !== undefined) return value.boolValue;
  if (value.intValue !== undefined) return Number(value.intValue);
  if (value.doubleValue !== undefined) return Number(value.doubleValue);
  if (value.arrayValue) return (value.arrayValue.values ?? []).map(jsonAnyValue);
  if (value.kvlistValue) return jsonAttributes(value.kvlistValue.values);
  if (value.bytesValue !== undefined) return value.bytesValue;
  return undefined;
}

function jsonAttributes(list: JsonKeyValue[] | undefined): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const kv of list ?? []) out[kv.key] = jsonAnyValue(kv.value);
  return out;
}

function nanos(value: unknown): bigint {
  if (value === undefined || value === null || value === "") return 0n;
  return BigInt(value as string | number);
}

/**
 * Reads OTLP JSON log exports: one `ExportLogsServiceRequest` object, an array of them, or JSON Lines with
 * one per line (the OpenTelemetry Collector file exporter's format).
 */
export function parseOtlpJson(text: string): OtlpLogRecord[] {
  const trimmed = text.trim();
  if (!trimmed) return [];
  let requests: unknown[];
  if (trimmed.startsWith("[")) requests = JSON.parse(trimmed);
  else {
    try {
      requests = [JSON.parse(trimmed)];
    } catch {
      requests = trimmed.split("\n").filter((line) => line.trim()).map((line) => JSON.parse(line));
    }
  }
  const out: OtlpLogRecord[] = [];
  for (const request of requests as Array<{ resourceLogs?: unknown[]; resource_logs?: unknown[] }>) {
    for (const rl of (request.resourceLogs ?? request.resource_logs ?? []) as any[]) {
      const resource = jsonAttributes(rl.resource?.attributes);
      for (const sl of (rl.scopeLogs ?? rl.scope_logs ?? []) as any[]) {
        const scope = sl.scope?.name;
        for (const r of (sl.logRecords ?? sl.log_records ?? []) as any[]) {
          out.push({
            timeUnixNano: nanos(r.timeUnixNano ?? r.time_unix_nano),
            observedTimeUnixNano: nanos(r.observedTimeUnixNano ?? r.observed_time_unix_nano),
            eventName: r.eventName ?? r.event_name ?? undefined,
            attributes: jsonAttributes(r.attributes),
            body: jsonAnyValue(r.body),
            resource,
            scope,
          });
        }
      }
    }
  }
  return out;
}

class ProtoReader {
  pos: number;
  private readonly view: DataView;
  constructor(readonly bytes: Uint8Array, start = 0, readonly end = bytes.length) {
    this.pos = start;
    this.view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  }
  get done(): boolean {
    return this.pos >= this.end;
  }
  varint(): bigint {
    let result = 0n;
    let shift = 0n;
    for (;;) {
      if (this.pos >= this.end) throw new Error("protobuf: truncated varint");
      const byte = this.bytes[this.pos++]!;
      result |= BigInt(byte & 0x7f) << shift;
      if (byte < 0x80) return result;
      shift += 7n;
    }
  }
  uint(): number {
    return Number(this.varint());
  }
  fixed64(): bigint {
    const value = this.view.getBigUint64(this.pos, true);
    this.pos += 8;
    return value;
  }
  double(): number {
    const value = this.view.getFloat64(this.pos, true);
    this.pos += 8;
    return value;
  }
  sub(): ProtoReader {
    const length = this.uint();
    const start = this.pos;
    this.pos += length;
    if (this.pos > this.end) throw new Error("protobuf: truncated message");
    return new ProtoReader(this.bytes, start, start + length);
  }
  string(): string {
    const r = this.sub();
    return decoder.decode(this.bytes.subarray(r.pos, r.end));
  }
  skip(wireType: number): void {
    if (wireType === 0) this.varint();
    else if (wireType === 1) this.pos += 8;
    else if (wireType === 2) {
      const length = this.uint();
      this.pos += length;
    }
    else if (wireType === 5) this.pos += 4;
    else throw new Error(`protobuf: unsupported wire type ${wireType}`);
  }
  *fields(): Generator<[field: number, wireType: number]> {
    while (this.pos < this.end) {
      const tag = this.uint();
      yield [tag >>> 3, tag & 7];
    }
  }
}

const decoder = new TextDecoder();

function protoAnyValue(r: ProtoReader): unknown {
  let value: unknown;
  for (const [field, wire] of r.fields()) {
    if (field === 1 && wire === 2) value = r.string();
    else if (field === 2 && wire === 0) value = r.varint() !== 0n;
    else if (field === 3 && wire === 0) value = Number(BigInt.asIntN(64, r.varint()));
    else if (field === 4 && wire === 1) value = r.double();
    else if (field === 5 && wire === 2) {
      const values: unknown[] = [];
      const arr = r.sub();
      for (const [f, w] of arr.fields()) {
        if (f === 1 && w === 2) values.push(protoAnyValue(arr.sub()));
        else arr.skip(w);
      }
      value = values;
    } else if (field === 6 && wire === 2) {
      const list = r.sub();
      const out: Record<string, unknown> = {};
      for (const [f, w] of list.fields()) {
        if (f === 1 && w === 2) protoKeyValue(list.sub(), out);
        else list.skip(w);
      }
      value = out;
    } else if (field === 7 && wire === 2) {
      const sub = r.sub();
      value = sub.bytes.slice(sub.pos, sub.end);
    } else r.skip(wire);
  }
  return value;
}

function protoKeyValue(r: ProtoReader, into: Record<string, unknown>): void {
  let key = "";
  let value: unknown;
  for (const [field, wire] of r.fields()) {
    if (field === 1 && wire === 2) key = r.string();
    else if (field === 2 && wire === 2) value = protoAnyValue(r.sub());
    else r.skip(wire);
  }
  into[key] = value;
}

function protoAttributesOf(r: ProtoReader, attributeField: number): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [field, wire] of r.fields()) {
    if (field === attributeField && wire === 2) protoKeyValue(r.sub(), out);
    else r.skip(wire);
  }
  return out;
}

function protoLogRecord(r: ProtoReader, resource: Record<string, unknown>, scope: string | undefined): OtlpLogRecord {
  const record: OtlpLogRecord = {
    timeUnixNano: 0n,
    observedTimeUnixNano: 0n,
    eventName: undefined,
    attributes: {},
    body: undefined,
    resource,
    scope,
  };
  for (const [field, wire] of r.fields()) {
    if (field === 1 && wire === 1) record.timeUnixNano = r.fixed64();
    else if (field === 11 && wire === 1) record.observedTimeUnixNano = r.fixed64();
    else if (field === 5 && wire === 2) record.body = protoAnyValue(r.sub());
    else if (field === 6 && wire === 2) protoKeyValue(r.sub(), record.attributes);
    else if (field === 12 && wire === 2) record.eventName = r.string();
    else r.skip(wire);
  }
  return record;
}

function protoRequest(r: ProtoReader, out: OtlpLogRecord[]): void {
  for (const [field, wire] of r.fields()) {
    if (field !== 1 || wire !== 2) {
      r.skip(wire);
      continue;
    }
    const rl = r.sub();
    let resource: Record<string, unknown> = {};
    const scopeLogs: ProtoReader[] = [];
    for (const [f, w] of rl.fields()) {
      if (f === 1 && w === 2) resource = protoAttributesOf(rl.sub(), 1);
      else if (f === 2 && w === 2) scopeLogs.push(rl.sub());
      else rl.skip(w);
    }
    for (const sl of scopeLogs) {
      let scope: string | undefined;
      const records: ProtoReader[] = [];
      for (const [f, w] of sl.fields()) {
        if (f === 1 && w === 2) {
          const s = sl.sub();
          for (const [sf, sw] of s.fields()) {
            if (sf === 1 && sw === 2) scope = s.string();
            else s.skip(sw);
          }
        } else if (f === 2 && w === 2) records.push(sl.sub());
        else sl.skip(w);
      }
      for (const record of records) out.push(protoLogRecord(record, resource, scope));
    }
  }
}

/**
 * Reads OTLP protobuf log exports: one binary `ExportLogsServiceRequest`, as sent to `/v1/logs`, or with
 * `delimited: true`, a stream of them each prefixed by its length as a 4-byte big-endian integer (the
 * OpenTelemetry Collector file exporter's `proto` format).
 */
export function parseOtlpProtobuf(bytes: Uint8Array, options: { delimited?: boolean } = {}): OtlpLogRecord[] {
  const out: OtlpLogRecord[] = [];
  if (!options.delimited) {
    protoRequest(new ProtoReader(bytes), out);
    return out;
  }
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let pos = 0;
  while (pos + 4 <= bytes.length) {
    const length = view.getUint32(pos);
    pos += 4;
    if (pos + length > bytes.length) throw new Error("protobuf: truncated delimited message");
    protoRequest(new ProtoReader(bytes, pos, pos + length), out);
    pos += length;
  }
  return out;
}
