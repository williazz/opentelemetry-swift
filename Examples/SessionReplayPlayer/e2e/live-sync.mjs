// Measures how well a replay page keeps its replay in step with the recording beside it, on live playback
// in a real browser: drift, event offset and recovery, sampled at each presented video frame.
//
//   node e2e/live-sync.mjs --root <site dir> --page <path?query> [--kind h2h|compare] [--browser chromium|webkit]
//       [--decode palette|match] [--mode disrupt|tour] [--rate 1] [--out result.json]
//
// Each video frame callback reads the frame the video presents (its media time and pixels); an animation
// frame queued from it, which runs after the page's own drawing for that frame, reads what the replay cell
// shows. Drift is replay content time minus video time, from the page's reported time (its scrubber,
// which every page sets to the time it drew) and independently from the cell's pixels: a colour code on
// the sync fixture ("palette"), or the nearest rendering of each timeline record on real runs ("match").
import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import { colourAt, nearestCode, STEP_MS } from "./sync-palette.mjs";

export const BAR = { driftP95Ms: 33.4, eventOffsetP95Ms: 100, recoveryMaxMs: 250 };
const SETTLE_MS = BAR.recoveryMaxMs;
const MIME = { ".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript", ".json": "application/json",
  ".jsonl": "application/json", ".mp4": "video/mp4", ".webm": "video/webm", ".css": "text/css" };

/**
 * A static server with byte ranges, a bandwidth cap for media and a switch that holds media bytes back. Playwright's
 * WebKit fetches media in one request without a range and never waits on it mid-play, so only Chromium stalls here.
 */
export function serve(root, { mediaBytesPerSecond = 4_000_000 } = {}) {
  let heldUntil = 0;
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, "http://x");
    const file = path.join(root, decodeURIComponent(url.pathname));
    let stat;
    try { stat = fs.statSync(file); } catch { res.writeHead(404).end(); return; }
    if (stat.isDirectory()) { res.writeHead(404).end(); return; }
    const type = MIME[path.extname(file)] ?? "application/octet-stream";
    const media = type.startsWith("video/");
    const range = /bytes=(\d*)-(\d*)/.exec(req.headers.range ?? "");
    const start = range && range[1] ? Number(range[1]) : 0;
    const end = range && range[2] ? Number(range[2]) : stat.size - 1;
    res.writeHead(range ? 206 : 200, { "content-type": type, "accept-ranges": "bytes", "content-length": end - start + 1,
      ...(range ? { "content-range": `bytes ${start}-${end}/${stat.size}` } : {}), "cache-control": "no-store" });
    if (!media) { fs.createReadStream(file, { start, end }).pipe(res); return; }
    const fd = fs.openSync(file, "r");
    const chunk = 64 * 1024, tickMs = Math.max(5, (chunk / mediaBytesPerSecond) * 1000);
    let at = start, closed = false;
    res.on("close", () => { closed = true; });
    const pump = () => {
      if (closed || at > end) { fs.closeSync(fd); if (!closed) res.end(); return; }
      if (Date.now() < heldUntil) { setTimeout(pump, 20); return; }
      const n = Math.min(chunk, end - at + 1), buf = Buffer.alloc(n);
      fs.readSync(fd, buf, 0, n, at);
      at += n;
      res.write(buf);
      setTimeout(pump, tickMs);
    };
    pump();
  });
  return new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve({
    url: `http://127.0.0.1:${server.address().port}`,
    holdMedia: (ms) => { heldUntil = Date.now() + ms; },
    close: () => new Promise((r) => { server.closeAllConnections(); server.close(r); }),
  })));
}

const KINDS = {
  h2h: { video: "#video", canvas: "#c0v0", scrub: "#scrub", play: "#play", speed: "#speed", manifestParam: "manifest", manifestDefault: "data/h2h.json" },
  compare: { video: "#video", canvas: "#screen", scrub: "#scrub", play: "#play", speed: "#speed", manifestParam: "manifest", manifestDefault: "data/runs.json" },
  element: { video: "#video", element: "otel-session-replay", scrub: "#scrub", play: "#play", speed: "#speed", manifestParam: "manifest", manifestDefault: "runs.json" },
};

/** Browser side: installs the sampler. Runs inside the page. */
async function installProbe({ kind, decode, palette }) {
  const $ = (s) => document.querySelector(s);
  const video = $(kind.video), scrub = $(kind.scrub);
  const canvasOf = () => (kind.element ? $(kind.element)?.shadowRoot?.querySelector("canvas") : $(kind.canvas));
  const reported = () => {
    if (!kind.element) return Number(scrub.value) * 1000;
    const el = $(kind.element);
    return el.timeline.startMs + el.currentTime * 1000 - startMs;
  };
  const params = new URLSearchParams(location.search);
  const manifest = await (await fetch(params.get(kind.manifestParam) || kind.manifestDefault)).json();
  const entry = kind.manifestDefault.includes("h2h")
    ? manifest.find((a) => a.app === params.get("app")) ?? manifest[0]
    : manifest.find((r) => r.id === params.get("run")) ?? manifest[0];
  const startMs = entry.videoStartEpochMs;
  const W = 24, H = 52;
  const grabber = document.createElement("canvas");
  grabber.width = W; grabber.height = H;
  const g = grabber.getContext("2d", { willReadFrequently: true });
  const grab = (source, sx = 0, sy = 0, sw, sh) => {
    g.clearRect(0, 0, W, H);
    if (sw) g.drawImage(source, sx, sy, sw, sh, 0, 0, W, H); else g.drawImage(source, 0, 0, W, H);
    return g.getImageData(0, 0, W, H).data;
  };
  const centre = (data) => {
    let r = 0, gg = 0, b = 0, n = 0;
    for (let y = Math.floor(H * 0.35); y < Math.floor(H * 0.75); y++)
      for (let x = Math.floor(W * 0.25); x < Math.floor(W * 0.75); x++) { const i = (y * W + x) * 4; r += data[i]; gg += data[i + 1]; b += data[i + 2]; n++; }
    return [r / n, gg / n, b / n];
  };
  const gray = (data) => { const out = new Float32Array(W * H); for (let i = 0; i < W * H; i++) out[i] = data[i * 4] * 0.3 + data[i * 4 + 1] * 0.59 + data[i * 4 + 2] * 0.11; return out; };

  let refs = null, frameTimes = null;
  if (decode === "match") {
    const records = ReplayPlayer.parseOtlpLogs(await (await fetch(kind.manifestDefault.includes("h2h") ? entry.runs.c0.logs : entry.logs)).text());
    const sessionId = kind.manifestDefault.includes("h2h") ? entry.runs.c0.sessionId : entry.sessionId || ReplayPlayer.sessions(records).at(-1).id;
    const timeline = ReplayPlayer.buildTimeline(records, sessionId);
    const images = new Map();
    await Promise.all([...timeline.resources].map(([key, r]) => new Promise((done) => {
      const image = new Image(); image.onload = () => { images.set(key, image); done(); }; image.onerror = done;
      image.src = `data:${r.mimeType};base64,${r.data}`;
    })));
    frameTimes = timeline.frames.map((f) => f.timeMs);
    // Each reference is rasterized at the scale the page draws the measured canvas at, and the page stops
    // drawing touch markers: a reference drawn at another scale, or without the marker the canvas shows, can
    // match a neighbouring frame better than the frame the canvas shows, which reads as a false recovery.
    const measured = canvasOf();
    const displayHeight = Number(measured.dataset.drawHeight) || measured.height;
    ReplayPlayer.touchesNear = () => [];
    const ref = document.createElement("canvas");
    refs = timeline.frames.map((f, i) => {
      const frame = kind.manifestDefault.includes("h2h") ? f : ReplayPlayer.composeAt(timeline, f.timeMs);
      const scale = displayHeight / frame.viewport.height;
      ref.width = Math.round(frame.viewport.width * scale); ref.height = Math.round(frame.viewport.height * scale);
      const ctx = ref.getContext("2d");
      ReplayPlayer.render(ctx, frame, { scale, images });
      return gray(grab(ref));
    });
  }
  const state = window.__liveSync = { samples: [], waits: [], seeks: [], startMs, frameTimes, stepMs: palette ? palette.stepMs : null, t0: palette ? palette.t0 : null };
  const colour = (k) => [(40 + k * 29) % 256, (90 + k * 33) % 256, (150 + k * 41) % 256];
  const nearest = (rgb, from, to) => {
    let best = null, bestD = Infinity;
    for (let k = Math.max(0, from); k <= to; k++) { const c = colour(k); const d = Math.abs(c[0] - rgb[0]) + Math.abs(c[1] - rgb[1]) + Math.abs(c[2] - rgb[2]); if (d < bestD) { bestD = d; best = k; } }
    return bestD <= 45 ? best : null;
  };
  const codeAt = (data, appMs) => {
    const guess = Math.floor((appMs - palette.t0) / palette.stepMs);
    return nearest(centre(data), guess - 60, guess + 60);
  };
  const matchAt = (data, appMs) => {
    const live = gray(data);
    let guess = 0; while (guess + 1 < frameTimes.length && frameTimes[guess + 1] <= appMs) guess++;
    const dist = [];
    for (let k = Math.max(0, guess - 6); k <= Math.min(frameTimes.length - 1, guess + 6); k++) {
      let d = 0; const r = refs[k]; for (let i = 0; i < r.length; i++) d += Math.abs(r[i] - live[i]);
      dist.push([d / r.length, k]);
    }
    dist.sort((a, b) => a[0] - b[0]);
    const near = dist.filter(([d]) => d <= dist[0][0] + 0.5).map(([, k]) => k);
    return [Math.min(...near), Math.max(...near)];
  };
  video.addEventListener("waiting", () => state.waits.push(performance.now()));
  video.addEventListener("seeking", () => state.seeks.push([performance.now(), null]));
  video.addEventListener("seeked", () => { const open = state.seeks.at(-1); if (open && open[1] == null) open[1] = performance.now(); });
  let lastVideo = null;
  const onFrame = (now, meta) => {
    const mediaMs = meta.mediaTime * 1000, appMs = startMs + mediaMs;
    const v = grab(video);
    const sample = { wall: performance.now(), mediaMs, rate: video.playbackRate, paused: video.paused };
    if (decode === "palette") sample.videoCode = codeAt(v, appMs);
    else { const gv = gray(v); if (lastVideo) { let d = 0; for (let i = 0; i < gv.length; i++) d += Math.abs(gv[i] - lastVideo[i]); sample.videoChange = d / gv.length; } lastVideo = gv; }
    requestAnimationFrame(() => {
      sample.reportedMs = reported();
      const canvas = canvasOf();
      if (canvas && canvas.width) {
        const c = grab(canvas);
        if (decode === "palette") sample.replayCode = codeAt(c, appMs);
        else sample.replayRange = matchAt(c, appMs);
      }
      state.samples.push(sample);
    });
    video.requestVideoFrameCallback(onFrame);
  };
  video.requestVideoFrameCallback(onFrame);
}

const quantile = (xs, q) => {
  if (!xs.length) return null;
  const s = [...xs].sort((a, b) => a - b), k = (s.length - 1) * q, lo = Math.floor(k), hi = Math.ceil(k);
  return s[lo] + (s[hi] - s[lo]) * (k - lo);
};
const summary = (xs) => ({ n: xs.length, p50: quantile(xs, 0.5), p95: quantile(xs, 0.95), max: xs.length ? Math.max(...xs) : null });
const round = (o) => JSON.parse(JSON.stringify(o, (k, v) => (typeof v === "number" ? Math.round(v * 10) / 10 : v)));

/** Node side: turns samples and disruption marks into the sync metrics. */
export function analyse({ samples, marks, waits = [], seeks = [], startMs, frameTimes, stepMs, t0 }) {
  const disrupted = (wall) => marks.some((m) => wall >= m.wall && wall < m.endWall + SETTLE_MS);
  const playing = samples.filter((s) => !s.paused);
  const steady = playing.filter((s) => !disrupted(s.wall));
  const reported = steady.map((s) => Math.abs(s.reportedMs - s.mediaMs));
  const interval = (s) => {
    if (stepMs != null) return s.replayCode == null ? null : [t0 + s.replayCode * stepMs, t0 + (s.replayCode + 1) * stepMs];
    if (!s.replayRange) return null;
    const [a, b] = s.replayRange;
    return [frameTimes[a], b + 1 < frameTimes.length ? frameTimes[b + 1] : Infinity];
  };
  const contentDrift = (s) => {
    const iv = interval(s); if (!iv) return null;
    const v = startMs + s.mediaMs;
    return v < iv[0] ? iv[0] - v : v >= iv[1] ? iv[1] - v : 0;
  };
  const decoded = steady.map(contentDrift).filter((d) => d != null).map(Math.abs);
  const undecoded = steady.filter((s) => contentDrift(s) == null).length;

  const offsets = [];
  if (stepMs != null) {
    const firstSeen = (key) => { const m = new Map(); for (const s of playing) if (s[key] != null && !m.has(s[key])) m.set(s[key], s); return m; };
    const shown = firstSeen("replayCode"), presented = firstSeen("videoCode");
    for (const [k, r] of shown) {
      const v = presented.get(k);
      if (!v || disrupted(r.wall) || disrupted(v.wall) || k === playing[0]?.replayCode) continue;
      offsets.push(Math.abs(r.wall - v.wall) * r.rate);
    }
  } else {
    const onsets = playing.filter((s, i) => s.videoChange > 4 && !(playing[i - 1]?.videoChange > 4)).map((s) => s.wall);
    for (let i = 1; i < playing.length; i++) {
      const a = playing[i - 1].replayRange, b = playing[i].replayRange;
      if (!a || !b || b[0] <= a[1] || b[0] - a[1] > 3 || disrupted(playing[i].wall)) continue;
      const w = playing[i].wall, near = onsets.reduce((best, o) => (Math.abs(o - w) < Math.abs(best - w) ? o : best), Infinity);
      offsets.push(Number.isFinite(near) && Math.abs(near - w) <= 1500 ? Math.abs(w - near) * playing[i].rate : 1500);
    }
  }

  const inSync = (s) => { const d = contentDrift(s); return Math.abs(s.reportedMs - s.mediaMs) <= BAR.driftP95Ms && (d == null || Math.abs(d) <= BAR.driftP95Ms); };
  const recovery = marks.map((m, i) => {
    const until = marks[i + 1]?.wall ?? Infinity;
    const window = samples.filter((s) => s.wall >= m.endWall && s.wall < until && !s.paused);
    const stalled = waits.some((w) => w >= m.wall && w < until) || seeks.some(([a, b]) => a >= m.wall && a < until && (b ?? until) - a >= 500);
    if (!window.length || !inSync(window.at(-1))) return { event: m.event, ms: null, stalled };
    const lastBad = window.findLastIndex((s) => !inSync(s));
    return { event: m.event, ms: lastBad < 0 ? 0 : window[lastBad + 1].wall - m.endWall, stalled };
  });
  const recoveryMs = recovery.map((r) => (r.ms == null ? Infinity : Math.max(0, r.ms)));
  const result = {
    samples: samples.length, playingSamples: playing.length, undecoded,
    driftReportedMs: summary(reported), driftContentMs: summary(decoded), eventOffsetMs: summary(offsets),
    driftOutOfSyncShare: playing.length ? playing.filter((s) => !inSync(s)).length / playing.length : null,
    recovery, recoveryMs: summary(recoveryMs.filter(Number.isFinite)), unrecovered: recoveryMs.filter((r) => !Number.isFinite(r)).length,
  };
  const p95 = (x) => x.p95 ?? Infinity;
  result.pass = {
    drift: p95(result.driftReportedMs) <= BAR.driftP95Ms && p95(result.driftContentMs) <= BAR.driftP95Ms,
    eventOffset: p95(result.eventOffsetMs) <= BAR.eventOffsetP95Ms,
    recovery: result.unrecovered === 0 && (result.recoveryMs.max ?? 0) <= BAR.recoveryMaxMs,
  };
  result.pass.all = result.pass.drift && result.pass.eventOffset && result.pass.recovery;
  return round(result);
}

/** Drives one page through playback at 1x, a seek, a speed change to 2x, a hidden-tab interval and a media stall;
 * in "tour" mode, through the whole recording at one rate with no disruption, for event offsets over every transition. */
export async function measure(page, server, { url, kind = "h2h", decode = "palette", browserName = "chromium", palette = null, mode = "disrupt", rate = 1 }) {
  const k = KINDS[kind];
  await page.goto(`${server.url}/${url}`);
  await page.waitForFunction((sel) => { const v = document.querySelector(sel.video), s = document.querySelector(sel.scrub);
    const c = sel.element ? document.querySelector(sel.element)?.shadowRoot?.querySelector("canvas") : document.querySelector(sel.canvas);
    return v && v.readyState >= 2 && c && c.width > 0 && Number(s.max) > 0; }, k, { timeout: 60_000 });
  await page.evaluate(installProbe, { kind: k, decode, palette });
  const wall = () => page.evaluate(() => performance.now());
  const marks = [];
  const disrupt = async (event, action) => { const at = await wall(); await action(); marks.push({ event, wall: at, endWall: await wall() }); };
  const scrubTo = (seconds) => page.evaluate(([sel, s]) => { const el = document.querySelector(sel); el.value = String(s); el.dispatchEvent(new Event("input", { bubbles: true })); }, [k.scrub, seconds]);
  const min = await page.evaluate((sel) => Number(document.querySelector(sel).min), k.scrub);
  const max = await page.evaluate((sel) => Number(document.querySelector(sel).max), k.scrub);
  if (mode === "tour") {
    await scrubTo(min);
    if (rate !== 1) await page.selectOption(k.speed, String(rate));
    await page.click(k.play);
    await page.waitForFunction(([sel, end]) => { const v = document.querySelector(sel); return v.ended || v.currentTime >= end; },
      [k.video, max - 0.25], { timeout: ((max - min) / rate + 60) * 1000, polling: 250 });
    await page.evaluate((sel) => document.querySelector(sel).paused || document.querySelector(sel).pause(), k.video).catch(() => {});
    const data = await page.evaluate(() => window.__liveSync);
    const result = analyse({ ...data, marks });
    Object.defineProperty(result, "raw", { value: { ...data, marks }, enumerable: false });
    return result;
  }
  await scrubTo(min + 0.5);
  await page.click(k.play);
  await page.waitForTimeout(4000);
  await disrupt("seek", () => scrubTo(min + (max - min) * 0.3));
  await page.waitForTimeout(3000);
  await disrupt("speed", () => page.selectOption(k.speed, "2"));
  await page.waitForTimeout(3000);
  if (browserName === "chromium") {
    const cdp = await page.context().newCDPSession(page);
    await disrupt("hidden", async () => {
      await cdp.send("Page.setWebLifecycleState", { state: "frozen" });
      await page.waitForTimeout(2000).catch(() => {});
      await cdp.send("Page.setWebLifecycleState", { state: "active" });
    });
    await page.waitForTimeout(2000);
  }
  await disrupt("stall", async () => {
    server.holdMedia(1500);
    await scrubTo(min + (max - min) * 0.85);
    await page.waitForTimeout(1500);
  });
  await page.waitForTimeout(3000);
  await page.evaluate((sel) => document.querySelector(sel).paused || document.querySelector(sel).pause(), k.video).catch(() => {});
  const data = await page.evaluate(() => window.__liveSync);
  const result = analyse({ ...data, marks });
  Object.defineProperty(result, "raw", { value: { ...data, marks }, enumerable: false });
  return result;
}

async function main() {
  const args = Object.fromEntries(process.argv.slice(2).reduce((acc, a, i, all) => (a.startsWith("--") ? [...acc, [a.slice(2), all[i + 1]]] : acc), []));
  const { chromium, webkit } = await import("@playwright/test");
  const browserName = args.browser ?? "chromium";
  const browser = await (browserName === "webkit" ? webkit : chromium).launch(browserName === "chromium" && args.channel ? { channel: args.channel } : {});
  const server = await serve(path.resolve(args.root), { mediaBytesPerSecond: Number(args.bps ?? 4_000_000) });
  const page = await browser.newPage({ viewport: { width: 1600, height: 1000 } });
  const palette = args.decode === "palette" ? { t0: Number(args.t0 ?? 1_765_000_000_000), stepMs: STEP_MS } : null;
  try {
    const result = await measure(page, server, { url: args.page, kind: args.kind ?? "h2h", decode: args.decode ?? "match", browserName, palette,
      mode: args.mode ?? "disrupt", rate: Number(args.rate ?? 1) });
    const out = JSON.stringify({ page: args.page, browser: browserName, ...result }, null, 1);
    if (args.out) {
      fs.writeFileSync(args.out, out + "\n");
      fs.writeFileSync(args.out.replace(/\.json$/, ".samples.json"), JSON.stringify(result.raw));
    }
    console.log(out);
  } finally {
    await browser.close();
    await server.close();
  }
}

if (import.meta.url === `file://${process.argv[1]}`) main().catch((e) => { console.error(e); process.exit(1); });
export { colourAt, nearestCode };
