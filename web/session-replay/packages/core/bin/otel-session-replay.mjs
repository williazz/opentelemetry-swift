#!/usr/bin/env node
import { readFileSync, writeFileSync } from "node:fs";
import { gunzipSync, gzipSync } from "node:zlib";
import { parseArgs } from "node:util";
import { listSessions, parseOtlpJson, parseOtlpProtobuf, toReplayRecords, toSessionFile } from "../dist/index.js";

const USAGE = `Usage:
  otel-session-replay list <logs>...
  otel-session-replay export <logs>... [--session <session.id>] [--output <file.json | file.json.gz>]

<logs> are OTLP log exports: JSON (one ExportLogsServiceRequest, an array, or JSON Lines) or protobuf
(one request, or the Collector file exporter's length-delimited stream), optionally gzip-compressed.
export writes one session as a static session file for <otel-session-replay src="...">. Bodies are
copied as captured, so text and images stay masked exactly as the app masked them. Resource
attributes are cut to an allowlist (service, OS, device model, SDK). Without --session, the input
must hold exactly one session. Without --output, the file goes to stdout.`;

function readLogs(path) {
  let bytes = readFileSync(path);
  if (bytes[0] === 0x1f && bytes[1] === 0x8b) bytes = gunzipSync(bytes);
  const first = bytes.find((b) => b !== 0x20 && b !== 0x0a && b !== 0x0d && b !== 0x09);
  if (first === 0x7b || first === 0x5b) return parseOtlpJson(bytes.toString("utf8"));
  return parseOtlpProtobuf(new Uint8Array(bytes.buffer, bytes.byteOffset, bytes.byteLength), { delimited: bytes[0] !== 0x0a });
}

function fail(message) {
  process.stderr.write(`otel-session-replay: ${message}\n`);
  process.exit(1);
}

const { positionals, values } = parseArgs({
  allowPositionals: true,
  options: { session: { type: "string", short: "s" }, output: { type: "string", short: "o" }, help: { type: "boolean", short: "h" } },
});
const [command, ...inputs] = positionals;
if (values.help || !command) {
  process.stdout.write(USAGE + "\n");
  process.exit(values.help ? 0 : 1);
}
if (command !== "list" && command !== "export") fail(`unknown command "${command}"\n\n${USAGE}`);
if (!inputs.length) fail("no input files");

const logs = inputs.flatMap(readLogs);
const records = toReplayRecords(logs);
const sessions = listSessions(records);

if (command === "list") {
  for (const s of sessions) {
    process.stdout.write(`${s.id}\t${new Date(s.startMs).toISOString()}\t${((s.endMs - s.startMs) / 1000).toFixed(1)} s\t${s.records} records\n`);
  }
  process.exit(0);
}

let sessionId = values.session;
if (!sessionId) {
  if (sessions.length !== 1) fail(`found ${sessions.length} sessions; pick one with --session (see "otel-session-replay list")`);
  sessionId = sessions[0].id;
}
if (!sessions.some((s) => s.id === sessionId)) fail(`no replay records for session ${sessionId}`);
const resource = logs.find((l) => l.attributes["session.id"] === sessionId)?.resource ?? {};
const json = JSON.stringify(toSessionFile(records, sessionId, resource));
const output = values.output;
if (!output) process.stdout.write(json + "\n");
else {
  const bytes = output.endsWith(".gz") ? gzipSync(json, { level: 9 }) : Buffer.from(json);
  writeFileSync(output, bytes);
  process.stderr.write(`wrote ${output}: session ${sessionId}, ${bytes.length} bytes\n`);
}
