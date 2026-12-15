#!/usr/bin/env node
// Renders replay frames from OTLP JSON logs to PNG files, with no access to the app or a recording.
//
//   node render.js logs.jsonl out/                 every frame the replay shows
//   node render.js logs.jsonl out/ --every 500     one frame per 500 ms
//   node render.js logs.jsonl out/ --at 1733450000123,1733450001000
//   node render.js logs.jsonl out/ --at-file times.json    a JSON array of epoch ms
//
// Between records, declared animations and sampled scroll offsets play forward; --step shows each
// record unchanged until the next, as players did before those existed.
// Writes out/frames.json: for each PNG, the time it shows, the screen and the record it came from.
const fs = require("fs");
const path = require("path");
const { createCanvas, loadImage, GlobalFonts } = require("@napi-rs/canvas");

// Inter stands in for San Francisco where Apple's fonts are not installed, as on Linux.
for (const dir of ["/usr/share/fonts/opentype/inter", "/usr/share/fonts/truetype/inter"]) {
  if (fs.existsSync(dir)) GlobalFonts.loadFontsFromDir(dir);
}
const Player = require("./replay-player.js");

async function main() {
  const [input, outDir, ...rest] = process.argv.slice(2);
  if (!input || !outDir) {
    console.error("usage: render.js <logs.jsonl> <out-dir> [--every ms | --at t1,t2 | --at-file f] [--step] [--session id] [--scale n] [--no-touches]");
    process.exit(2);
  }
  const option = (name) => { const i = rest.indexOf(name); return i >= 0 ? rest[i + 1] : undefined; };
  const scale = Number(option("--scale") || 1);
  const records = Player.parseOtlpLogs(fs.readFileSync(input, "utf8"));
  const sessions = Player.sessions(records);
  if (!sessions.length) { console.error("no replay records"); process.exit(1); }
  const sessionId = option("--session") || sessions[sessions.length - 1].id;
  const timeline = Player.buildTimeline(records, sessionId);
  const images = new Map();
  for (const [id, r] of timeline.resources) images.set(id, await loadImage(Buffer.from(r.data, "base64")));

  let times;
  if (option("--at-file")) times = JSON.parse(fs.readFileSync(option("--at-file"), "utf8"));
  else if (option("--at")) times = option("--at").split(",").map(Number);
  else if (option("--every")) {
    const step = Number(option("--every"));
    const start = timeline.frames[0].timeMs, end = timeline.frames[timeline.frames.length - 1].timeMs;
    times = []; for (let t = start; t <= end; t += step) times.push(t);
  } else times = timeline.frames.map((f) => f.timeMs);

  fs.mkdirSync(outDir, { recursive: true });
  const index = [];
  for (const timeMs of times) {
    const frame = rest.includes("--step") ? Player.frameAt(timeline, timeMs) : Player.composeAt(timeline, timeMs);
    if (!frame) { index.push({ timeMs, file: null }); continue; }
    const canvas = createCanvas(Math.round(frame.viewport.width * scale), Math.round(frame.viewport.height * scale));
    const touches = rest.includes("--no-touches") ? [] : Player.touchesNear(timeline, timeMs, 400);
    Player.render(canvas.getContext("2d"), frame, { scale, images, touches });
    const file = `frame-${String(index.length).padStart(5, "0")}.png`;
    fs.writeFileSync(path.join(outDir, file), canvas.toBuffer("image/png"));
    index.push({ timeMs, file, frameTimeMs: frame.timeMs, sequence: frame.sequence, screen: frame.screen,
                 wireframes: frame.wireframes.length });
  }
  fs.writeFileSync(path.join(outDir, "frames.json"), JSON.stringify({ sessionId, gaps: timeline.gaps, frames: index }, null, 1));
  console.log(`${index.length} frames from session ${sessionId} (${timeline.frames.length} records, ${timeline.gaps.length} gaps)`);
}

main().catch((e) => { console.error(e); process.exit(1); });
