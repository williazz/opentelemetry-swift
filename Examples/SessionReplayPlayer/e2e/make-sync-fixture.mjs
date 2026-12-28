// Builds the live-sync fixture: a session whose screen colour changes every STEP_MS, and a recording of
// the same frames, so a page that keeps the replay in step with the video shows the same colour in both.
//
//   node e2e/make-sync-fixture.mjs [out-dir]     (default e2e/fixtures/sync; needs ffmpeg with libvpx-vp9)
//
// The recording starts LEAD_MS before the first record and carries no capture delay: video time v shows
// app time VIDEO_START_MS + v * 1000. Writes logs.jsonl, recording.webm, h2h.json and runs.json.
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { STEP_MS, colourAt } from "./sync-palette.mjs";

const PLAYER_DIR = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
export const T0_MS = 1_765_000_000_000;
const LEAD_MS = 500;
const VIDEO_START_MS = T0_MS - LEAD_MS;
const DURATION_MS = 60_000;
const FPS = 30;
const SESSION_ID = "sync-fixture";
const VIEWPORT = [390, 844, 3];

const hex = (rgb) => rgb.map((v) => v.toString(16).padStart(2, "0")).join("");

function line(event, timeMs, sequence, body) {
  const record = {
    timeUnixNano: `${timeMs}000000`, eventName: event,
    attributes: [{ key: "session.id", value: { stringValue: SESSION_ID } }, { key: "session.replay.sequence", value: { intValue: String(sequence) } }],
    body: { stringValue: JSON.stringify(body) },
  };
  return JSON.stringify({ resourceLogs: [{ resource: { attributes: [{ key: "service.name", value: { stringValue: "SyncFixture" } }] },
    scopeLogs: [{ scope: { name: "session-replay" }, logRecords: [record] }] }] });
}

function records() {
  const out = [];
  for (let k = 0; k < DURATION_MS / STEP_MS; k++) {
    const ts = T0_MS + k * STEP_MS;
    const label = { id: 2, k: "t", f: [20, 60, 350, 40], t: { v: `frame ${k}`, s: 28, b: true } };
    const touch = k % 10 === 5 ? { tch: [[ts, 0, 195, 700], [ts + 80, 2, 195, 700]] } : {};
    if (k === 0) {
      out.push(line("session.replay.snapshot", ts, k, { v: 1, ts, vp: VIEWPORT, scr: "SyncViewController",
        wf: [{ id: 1, k: "s", f: [0, 0, 390, 844], bg: hex(colourAt(k)) }, label], ...touch }));
    } else {
      out.push(line("session.replay.mutation", ts, k, { v: 1, ts, up: [{ id: 1, bg: hex(colourAt(k)) }, { id: 2, t: label.t }], ...touch }));
    }
  }
  return out;
}

function main() {
  const out = path.resolve(process.argv[2] ?? path.join(PLAYER_DIR, "e2e", "fixtures", "sync"));
  fs.mkdirSync(out, { recursive: true });
  const logs = path.join(out, "logs.jsonl");
  fs.writeFileSync(logs, records().join("\n") + "\n");
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "sync-fixture-"));
  const times = [];
  for (let i = 0; i < ((LEAD_MS + DURATION_MS) * FPS) / 1000; i++) times.push(Math.round(VIDEO_START_MS + (i * 1000) / FPS));
  fs.writeFileSync(path.join(tmp, "times.json"), JSON.stringify(times));
  execFileSync("node", [path.join(PLAYER_DIR, "render.js"), logs, tmp, "--at-file", path.join(tmp, "times.json"), "--step", "--no-touches", "--scale", "0.5"], { stdio: "inherit" });
  const index = JSON.parse(fs.readFileSync(path.join(tmp, "frames.json"), "utf8")).frames;
  const first = index.find((f) => f.file).file;
  index.forEach((f, i) => fs.copyFileSync(path.join(tmp, f.file ?? first), path.join(tmp, `v${String(i).padStart(5, "0")}.png`)));
  execFileSync("ffmpeg", ["-loglevel", "error", "-y", "-framerate", String(FPS), "-i", path.join(tmp, "v%05d.png"),
    "-c:v", "libvpx-vp9", "-b:v", "0", "-crf", "40", "-row-mt", "1", "-g", String(FPS), "-pix_fmt", "yuv420p", path.join(out, "recording.webm")]);
  fs.rmSync(tmp, { recursive: true, force: true });
  const base = path.relative(PLAYER_DIR, out).split(path.sep).join("/");
  const run = { id: "sync", sessionId: SESSION_ID, logs: `${base}/logs.jsonl`, taps: [T0_MS], steps: [T0_MS] };
  fs.writeFileSync(path.join(out, "h2h.json"), JSON.stringify([{ app: "sync", runs: { c0: run, c1: run }, video: `${base}/recording.webm`,
    videoStartEpochMs: VIDEO_START_MS, endEpochMs: T0_MS + DURATION_MS, alignment: { method: "synthetic", offsetMs: 0 }, segments: [] }], null, 1) + "\n");
  fs.writeFileSync(path.join(out, "runs.json"), JSON.stringify([{ id: "sync", label: "sync fixture", logs: `${base}/logs.jsonl`,
    video: `${base}/recording.webm`, videoStartEpochMs: VIDEO_START_MS, sessionId: SESSION_ID }], null, 1) + "\n");
  console.log(`${out}: ${DURATION_MS / STEP_MS} records, ${times.length} video frames`);
}

main();
