#!/usr/bin/env node
import { readFileSync, writeFileSync } from "node:fs";
import { gunzipSync, gzipSync } from "node:zlib";
import { parseArgs } from "node:util";
import { existsSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { createHash } from "node:crypto";
import { homedir } from "node:os";
import { dirname } from "node:path";
import { animationKey, buildTimeline, loadAnimation, timelineAssets, playbackStateAt, tileUrl, tilesFor, fromSessionFile, isSessionFile, listSessions, parseOtlpJson, parseOtlpProtobuf, toReplayRecords, toSessionFile } from "../dist/index.js";
import { renderAt } from "../dist/render.js";

const USAGE = `Usage:
  otel-session-replay list <logs>...
  otel-session-replay export <logs>... [--session <session.id>] [--output <file.json | file.json.gz>]
  otel-session-replay render <logs or session file>... --output <dir> [--fps 30 | --at <epoch ms>,...]
      [--from <s>] [--to <s>] [--session <session.id>] [--scale 1] [--tween-ms 450] [--no-touches]
      [--assets <dir or URL with {h}>]
      [--map-tiles <url template with {z} {x} {y}>]

render draws what <otel-session-replay> shows at each time, tweens, declared animations and touch marks
included, to PNGs with @napi-rs/canvas, and writes <dir>/frames.json. --from and --to are seconds after
the session's first frame (default: the whole session); --at takes epoch milliseconds instead.
--assets (or OTEL_SESSION_REPLAY_ASSETS) is where animated images the app linked by hash are stored, with
{h} for the SHA-256, such as ./assets/{h}.gif; images the app linked by URL are fetched from it. Each animated
image that loads plays at the app's loop phase; the rest keep their recorded frame. frames.json lists which.
--map-tiles (or OTEL_SESSION_REPLAY_MAP_TILES) draws maps whose camera was recorded with raster tiles
from that server, cached under ~/.cache/otel-session-replay/tiles; without it they draw as a grid.

<logs> are OTLP log exports: JSON (one ExportLogsServiceRequest, an array, or JSON Lines) or protobuf
(one request, or the Collector file exporter's length-delimited stream), optionally gzip-compressed.
export writes one session as a static session file for <otel-session-replay src="...">. Bodies are
copied as captured, so text and images stay masked exactly as the app masked them. Resource
attributes are cut to an allowlist (service, OS, device model, SDK). Without --session, the input
must hold exactly one session. Without --output, the file goes to stdout.`;

const sessionFiles = [];

function readLogs(path) {
  let bytes = readFileSync(path);
  if (bytes[0] === 0x1f && bytes[1] === 0x8b) bytes = gunzipSync(bytes);
  const first = bytes.find((b) => b !== 0x20 && b !== 0x0a && b !== 0x0d && b !== 0x09);
  if (first === 0x7b || first === 0x5b) {
    const text = bytes.toString("utf8");
    if (first === 0x7b) {
      try {
        const value = JSON.parse(text);
        if (isSessionFile(value)) {
          sessionFiles.push(value);
          return [];
        }
      } catch {}
    }
    return parseOtlpJson(text);
  }
  return parseOtlpProtobuf(new Uint8Array(bytes.buffer, bytes.byteOffset, bytes.byteLength), { delimited: bytes[0] !== 0x0a });
}

function fail(message) {
  process.stderr.write(`otel-session-replay: ${message}\n`);
  process.exit(1);
}

const { positionals, values } = parseArgs({
  allowPositionals: true,
  options: {
    session: { type: "string", short: "s" },
    output: { type: "string", short: "o" },
    fps: { type: "string" },
    at: { type: "string" },
    "map-tiles": { type: "string" },
    from: { type: "string" },
    to: { type: "string" },
    scale: { type: "string" },
    "tween-ms": { type: "string" },
    "no-touches": { type: "boolean" },
    assets: { type: "string" },
    help: { type: "boolean", short: "h" },
  },
});
const [command, ...inputs] = positionals;
if (values.help || !command) {
  process.stdout.write(USAGE + "\n");
  process.exit(values.help ? 0 : 1);
}
if (!["list", "export", "render"].includes(command)) fail(`unknown command "${command}"\n\n${USAGE}`);
if (!inputs.length) fail("no input files");

const logs = inputs.flatMap(readLogs);
const records = [...toReplayRecords(logs), ...sessionFiles.flatMap(fromSessionFile)];
const sessions = listSessions(records);

if (command === "list") {
  for (const s of sessions) {
    process.stdout.write(`${s.id}\t${new Date(s.startMs).toISOString()}\t${((s.endMs - s.startMs) / 1000).toFixed(1)} s\t${s.records} records\n`);
  }
  process.exit(0);
}

if (command === "render") {
  await render();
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

async function render() {
  let canvasModule;
  try {
    canvasModule = await import("@napi-rs/canvas");
  } catch {
    fail("render needs @napi-rs/canvas: npm install @napi-rs/canvas");
  }
  const { createCanvas, loadImage, GlobalFonts } = canvasModule;
  for (const dir of ["/usr/share/fonts/opentype/inter", "/usr/share/fonts/truetype/inter"]) {
    if (existsSync(dir)) GlobalFonts.loadFontsFromDir(dir);
  }
  if (!values.output) fail("render needs --output <dir>");
  const sessionId = values.session ?? sessions[0]?.id;
  if (!sessionId) fail("no replay records");
  const timeline = buildTimeline(records, sessionId);
  if (!timeline.frames.length) fail(`no frames for session ${sessionId}`);
  const images = new Map();
  for (const [id, r] of timeline.resources) images.set(id, await loadImage(Buffer.from(r.data, "base64")));
  const { animations, animatedImages } = await loadAnimations(timeline, canvasModule);
  let times;
  if (values.at) times = values.at.split(",").map(Number);
  else {
    const fps = Number(values.fps ?? 30);
    if (!(fps > 0)) fail("--fps must be positive");
    const from = timeline.startMs + Number(values.from ?? 0) * 1000;
    const to = values.to === undefined ? timeline.endMs : timeline.startMs + Number(values.to) * 1000;
    times = [];
    for (let i = 0; from + (i * 1000) / fps <= to; i++) times.push(from + (i * 1000) / fps);
  }
  const scale = Number(values.scale ?? 1);
  const tweenMs = values["tween-ms"] === undefined ? undefined : Number(values["tween-ms"]);
  const mapTiles = await loadMapTiles(values["map-tiles"] ?? process.env.OTEL_SESSION_REPLAY_MAP_TILES, timeline, times, tweenMs, loadImage);
  mkdirSync(values.output, { recursive: true });
  const index = [];
  for (const timeMs of times) {
    const vp = timeline.frames[Math.max(0, timeline.frames.findLastIndex((f) => f.timeMs <= timeMs))].viewport;
    const canvas = createCanvas(Math.round(vp.width * scale), Math.round(vp.height * scale));
    const state = renderAt(canvas.getContext("2d"), timeline, timeMs, { scale, images, mapTiles, tweenMs, touches: !values["no-touches"], animations });
    const file = `frame-${String(index.length).padStart(5, "0")}.png`;
    writeFileSync(join(values.output, file), canvas.toBuffer("image/png"));
    const frame = timeline.frames[state.frameIndex];
    index.push({ timeMs, file, frameTimeMs: frame.timeMs, sequence: frame.sequence ?? null, progress: Number(state.progress.toFixed(4)),
                 screen: state.screen, wireframes: state.wireframes.length });
  }
  writeFileSync(join(values.output, "frames.json"), JSON.stringify({ sessionId, renderer: "@otel-session-replay/core renderAt", scale,
    tweenMs: tweenMs ?? 450, gaps: timeline.gaps, animatedImages, frames: index }, null, 1));
  process.stderr.write(`${index.length} frames from session ${sessionId} to ${values.output}\n`);
}

async function loadAnimations(timeline, { createCanvas, ImageData }) {
  const template = values.assets ?? process.env.OTEL_SESSION_REPLAY_ASSETS;
  const makeFrame = (rgba, width, height) => {
    const canvas = createCanvas(width, height);
    canvas.getContext("2d").putImageData(new ImageData(rgba, width, height), 0, 0);
    return canvas;
  };
  const fetchBytes = async (url) => {
    if (!/^https?:\/\//i.test(url)) return new Uint8Array(readFileSync(url.startsWith("file://") ? new URL(url) : url));
    const response = await fetch(url, { signal: AbortSignal.timeout(15_000) });
    if (!response.ok) throw new Error(`${response.status} ${url}`);
    return new Uint8Array(await response.arrayBuffer());
  };
  const animations = new Map();
  const animatedImages = [];
  for (const asset of timelineAssets(timeline)) {
    const key = animationKey(asset);
    const loaded = await loadAnimation(asset, fetchBytes, makeFrame, template);
    if (loaded) animations.set(key, loaded.animation);
    animatedImages.push({ key, origin: loaded?.origin ?? "recorded", frames: loaded?.animation.frames.length ?? 0 });
    process.stderr.write(`animated image ${key.slice(0, 16)}: ${loaded ? `${loaded.origin}, ${loaded.animation.frames.length} frames` : "recorded frame"}\n`);
  }
  return { animations, animatedImages };
}

/** Fetches, through a disk cache, every map tile the rendered times show, and returns them as a tile source. */
async function loadMapTiles(template, timeline, times, tweenMs, loadImage) {
  if (!template) return undefined;
  const wanted = new Map();
  for (const timeMs of times) {
    const state = playbackStateAt(timeline, timeMs, { maxTweenMs: tweenMs });
    for (const wf of state?.wireframes ?? []) for (const key of tilesFor(wf)) wanted.set(`${key.z}/${key.x}/${key.y}`, key);
  }
  if (!wanted.size) return undefined;
  const cache = join(homedir(), ".cache", "otel-session-replay", "tiles", createHash("sha1").update(template).digest("hex").slice(0, 12));
  const tiles = new Map();
  const queue = [...wanted.entries()];
  let failed = 0;
  async function worker() {
    for (let next = queue.shift(); next; next = queue.shift()) {
      const [id, key] = next;
      const file = join(cache, `${id}.img`);
      let bytes = existsSync(file) ? readFileSync(file) : undefined;
      if (!bytes) {
        try {
          const response = await fetch(tileUrl(template, key), { headers: { "User-Agent": "otel-session-replay-render/0.1 (+https://github.com/williazz/opentelemetry-swift)" }, signal: AbortSignal.timeout(15000) });
          if (!response.ok) throw new Error(String(response.status));
          bytes = Buffer.from(await response.arrayBuffer());
          mkdirSync(dirname(file), { recursive: true });
          writeFileSync(file, bytes);
        } catch {
          failed++;
          continue;
        }
      }
      tiles.set(id, await loadImage(bytes));
    }
  }
  await Promise.all(Array.from({ length: 8 }, worker));
  process.stderr.write(`${tiles.size} map tiles${failed ? `, ${failed} failed` : ""}\n`);
  return { tile: (z, x, y) => tiles.get(`${z}/${x}/${y}`) };
}
