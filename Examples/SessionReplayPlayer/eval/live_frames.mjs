// Renders what the live <otel-session-replay> element shows, web view pages included, at fixed session times,
// for motion_score.py --viewer frames. renderAt can't draw a web view's page, since rrweb rebuilds it as DOM;
// this mounts the element in headless Chromium, seeks it to each time and screenshots the replay.
//
//   node eval/live_frames.mjs <run_dir> --embed <dir with otel-session-replay.js> [--fps 30] [--out dir]
//       [--browser chromium|webkit] [--assets <asset store dir>]
//
// Times run every 1000/fps ms across the replay span score_run.py wrote to <run_dir>/eval/summary.json.
// The element is sized so its canvas is the viewport in points at 1 CSS pixel per point, with controls hidden.
// Writes <out>/frames.json, {frames: [{timeMs, file}]}, and one PNG per time; out defaults to
// <run_dir>/eval/cache/live-frames-<fps>. With --assets, the store (asset_store.py) is served beside the page and
// the element's assets attribute points at it, so images linked by hash load from it.
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
import { serve } from "../e2e/live-sync.mjs";

const require = createRequire(import.meta.url);
const { chromium, webkit } = require("@playwright/test");

const args = process.argv.slice(2);
const runDir = path.resolve(args[0]);
const option = (name, fallback) => {
  const i = args.indexOf(`--${name}`);
  return i >= 0 ? args[i + 1] : fallback;
};
const fps = Number(option("fps", "30"));
const embed = path.resolve(option("embed"));
const browserName = option("browser", "chromium");
const assets = option("assets") && path.resolve(option("assets"));
const out = path.resolve(option("out", path.join(runDir, "eval", "cache", `live-frames-${fps}`)));
const summary = JSON.parse(fs.readFileSync(path.join(runDir, "eval", "summary.json"), "utf8"));
const [firstMs, lastMs] = summary.replay.span_ms;
const { width, height } = summary.viewport;

const site = fs.mkdtempSync(path.join(fs.mkdtempSync("/tmp/live-frames-"), "site-"));
for (const file of fs.readdirSync(embed).filter((f) => f.endsWith(".js"))) fs.copyFileSync(path.join(embed, file), path.join(site, file));
fs.copyFileSync(path.join(runDir, "logs.jsonl"), path.join(site, "logs.jsonl"));
if (assets) fs.symlinkSync(assets, path.join(site, "assets"));
fs.writeFileSync(path.join(site, "index.html"), `<!doctype html><meta charset="utf-8">
<style>body{margin:0;background:#000}otel-session-replay{width:${width + 24}px;height:${height + 24}px;
--otel-replay-device-radius:0;--otel-replay-background:#000}</style>
<script type="module" src="otel-session-replay.js"></script>
<otel-session-replay hide-controls src="logs.jsonl" session-id="${summary.session_id}"${assets ? ' assets="assets/{h}"' : ""}></otel-session-replay>
<script type="module">
const el = document.querySelector("otel-session-replay");
el.addEventListener("loadedmetadata", () => { window.replayReady = true; });
window.showAt = async (timeMs) => {
  el.seek((timeMs - window.startMs) / 1000);
  for (let i = 0; i < 3; i++) await new Promise(requestAnimationFrame);
};
</script>`);

/** The element's time zero: the first frame of the session, as buildTimeline finds it. */
function timelineStartMs(logsPath, sessionId) {
  const frames = [];
  for (const line of fs.readFileSync(logsPath, "utf8").split("\n")) {
    if (!line.trim()) continue;
    for (const rl of JSON.parse(line).resourceLogs ?? []) for (const sl of rl.scopeLogs ?? []) for (const r of sl.logRecords ?? []) {
      if (!["session.replay.snapshot", "session.replay.mutation"].includes(r.eventName)) continue;
      const attrs = Object.fromEntries((r.attributes ?? []).map((a) => [a.key, a.value?.stringValue ?? Number(a.value?.intValue)]));
      if (attrs["session.id"] !== sessionId) continue;
      const body = JSON.parse(r.body?.stringValue ?? "{}");
      frames.push({ seq: attrs["session.replay.sequence"], snapshot: r.eventName.endsWith("snapshot"), ts: body.ts });
    }
  }
  frames.sort((a, b) => a.seq - b.seq);
  const first = frames.findIndex((f) => f.snapshot);
  return Math.min(...frames.slice(first).map((f) => f.ts));
}

const server = await serve(site);
const browser = await (browserName === "webkit" ? webkit : chromium).launch();
const page = await browser.newPage({ viewport: { width: width + 24, height: height + 24 }, deviceScaleFactor: 1 });
await page.goto(`${server.url}/index.html`);
await page.waitForFunction(() => window.replayReady, null, { timeout: 120_000 });
fs.mkdirSync(out, { recursive: true });
const frames = [];
await page.evaluate((s) => { window.startMs = s; }, timelineStartMs(path.join(runDir, "logs.jsonl"), summary.session_id));
const box = await page.evaluate(() => {
  const canvas = document.querySelector("otel-session-replay").shadowRoot.querySelector("canvas.view");
  const r = canvas.getBoundingClientRect();
  return { x: r.x, y: r.y, width: r.width, height: r.height };
});
for (let t = firstMs, i = 0; t <= lastMs; t += 1000 / fps, i++) {
  await page.evaluate((timeMs) => window.showAt(timeMs), t);
  const file = `f${String(i).padStart(5, "0")}.png`;
  await page.screenshot({ path: path.join(out, file), clip: box });
  frames.push({ timeMs: Math.round(t), file });
}
fs.writeFileSync(path.join(out, "frames.json"), JSON.stringify({ browser: browserName, fps, frames }));
await browser.close();
await server.close();
console.log(JSON.stringify({ frames: frames.length, out }));
