// Benchmarks rrweb 2.4.0 record against own-capture.js in Playwright WebKit.
//   node bench.mjs record --out DIR [--pages a,b] [--arms a,b] [--runs N] [--first R] [--seed S] [--workers W] [--label pilot]
//   node bench.mjs replay --out DIR [--workers W]
//   node bench.mjs score  --out DIR --csv data/runs.csv
import { webkit } from 'playwright';
import { createServer } from 'node:http';
import { readFileSync, writeFileSync, mkdirSync, existsSync, readdirSync, appendFileSync } from 'node:fs';
import { join, dirname, extname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { gzipSync } from 'node:zlib';
import { PNG } from 'pngjs';
import pixelmatch from 'pixelmatch';
import { PAGES } from './workloads.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const VIEWPORT = { width: 440, height: 956 };
const CONTEXT = {
  viewport: VIEWPORT,
  deviceScaleFactor: 2,
  isMobile: true,
  hasTouch: true,
  userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1',
  locale: 'en-US',
  timezoneId: 'America/Los_Angeles',
};
const SHOT_TIMES_MS = [1500, 4500, 7500, 10500, 13500, 15000, 18000, 21000, 22500, 25500, 28500, 30000];
const WORKLOAD_MS = 30000;
const SETTLE_MS = 1200;
const ARMS = ['own', 'rrweb', 'rrweb-masked', 'off'];
const REPLAYED_ARMS = new Set(['own', 'rrweb']);

const lib = (path) => readFileSync(join(HERE, path), 'utf8');
const RRWEB_RECORD = () => lib('node_modules/@rrweb/record/dist/record.umd.cjs');
const RRWEB_OPTIONS = {
  rrweb: { recordCrossOriginIframes: true, sampling: { scroll: 100, input: 'last', mousemove: false }, maskAllInputs: false },
  'rrweb-masked': {
    recordCrossOriginIframes: true, sampling: { scroll: 100, input: 'last', mousemove: false },
    maskTextSelector: '*', maskAllInputs: true, blockSelector: 'img,video,picture,canvas,svg image',
  },
};

export function initScript(arm) {
  const parts = [lib('meter.js')];
  if (arm === 'own') {
    parts.push(lib('own-capture.js'), `
      if (window === window.top) {
        window.__events = [];
        window.__meter.startedAt = performance.now();
        window.__meter.run(() => window.ownCapture((e) => window.__events.push(e)));
      }`);
  } else if (arm.startsWith('rrweb')) {
    parts.push(RRWEB_RECORD(), `
      (() => {
        let crossOrigin = false;
        try { void window.top.location.href; } catch { crossOrigin = true; }
        if (window !== window.top && !crossOrigin) return;
        window.__events = [];
        window.__meter.startedAt = performance.now();
        const options = ${JSON.stringify(RRWEB_OPTIONS[arm])};
        window.__meter.run(() => window.rrwebRecord.record({ ...options, emit: (e) => window.__events.push(e) }));
      })();`);
  }
  return parts.join('\n;\n');
}

const MIME = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.cjs': 'text/javascript' };
const LIB_FILES = {
  '/lib/rrweb-replay.js': 'node_modules/@rrweb/replay/dist/replay.umd.cjs',
  '/lib/rrweb-replay.css': 'node_modules/@rrweb/replay/dist/style.css',
  '/lib/own-replay.js': 'own-replay.js',
};
export function serve() {
  const handler = (req, res) => {
    const path = new URL(req.url, 'http://x').pathname;
    const file = LIB_FILES[path] ? join(HERE, LIB_FILES[path]) : join(HERE, 'pages', path.replace(/^\/+/, '') || 'index.html');
    if (!file.startsWith(HERE) || !existsSync(file)) { res.writeHead(404); res.end(); return; }
    res.writeHead(200, { 'content-type': MIME[extname(file)] || 'application/octet-stream', 'cache-control': 'no-store' });
    res.end(readFileSync(file));
  };
  return [8701, 8702, 8703].map((port) => createServer(handler).listen(port, port === 8702 ? 'localhost' : '127.0.0.1'));
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
function mulberry32(seed) {
  return () => {
    seed |= 0; seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
export function schedule(pages, arms, runs, first, seed) {
  const rand = mulberry32(seed);
  const jobs = [];
  for (let run = first; run < first + runs; run++) {
    for (const page of pages) {
      const order = [...arms];
      for (let i = order.length - 1; i > 0; i--) {
        const j = Math.floor(rand() * (i + 1));
        [order[i], order[j]] = [order[j], order[i]];
      }
      for (const arm of order) jobs.push({ page, arm, run });
    }
  }
  return jobs;
}

async function pool(jobs, workers, work) {
  let next = 0;
  await Promise.all(Array.from({ length: workers }, async (_, w) => {
    const browser = await webkit.launch();
    try {
      while (next < jobs.length) {
        const job = jobs[next++];
        try { await work(browser, job, w); } catch (error) { console.error(`${job.page}/${job.arm}/${job.run}: ${error.message.split('\n')[0]}`); }
      }
    } finally { await browser.close(); }
  }));
}

async function recordRun(browser, { page: pageName, arm, run }, out, label) {
  const spec = PAGES[pageName];
  const dir = join(out, 'runs', pageName, arm, String(run));
  mkdirSync(join(dir, 'live'), { recursive: true });
  const context = await browser.newContext(CONTEXT);
  try {
    await context.addInitScript({ content: initScript(arm) });
    const page = await context.newPage();
    const navStart = Date.now();
    await page.goto(spec.url, { waitUntil: 'load', timeout: 45000 });
    if (spec.ready) await spec.ready(page);
    const t0 = Date.now();
    const shots = [];
    const shooter = (async () => {
      for (const [k, at] of SHOT_TIMES_MS.entries()) {
        await sleep(Math.max(0, t0 + at - Date.now()));
        const ts = Date.now();
        const png = await page.screenshot({ type: 'png', animations: 'allow', caret: 'initial', timeout: 10000 });
        writeFileSync(join(dir, 'live', `${String(k).padStart(2, '0')}.png`), png);
        shots.push({ k, at, ts });
      }
    })();
    const actor = (async () => {
      for (const step of spec.steps) {
        await sleep(Math.max(0, t0 + step.at - Date.now()));
        try { await step.do(page); } catch (error) { console.error(`${pageName}/${arm}/${run} step@${step.at}: ${error.message.split('\n')[0]}`); }
      }
    })();
    await Promise.all([shooter, actor]);
    await sleep(Math.max(0, t0 + WORKLOAD_MS - Date.now()));
    const end = Date.now();
    const frames = await Promise.all(page.frames().map((frame) => frame.evaluate(() => {
      const m = window.__meter;
      return m && { totalMs: m.totalMs, longestMs: m.longestMs, calls: m.calls, longFrames: m.longFrames, frames: m.frames, top: window === window.top };
    }).catch(() => null)));
    const metered = frames.filter(Boolean);
    const top = metered.find((m) => m.top) || { longFrames: 0, frames: 0 };
    const eventsJson = arm === 'off' ? '[]' : await page.evaluate(() => JSON.stringify(window.__events || []));
    const events = JSON.parse(eventsJson);
    const timeOrigin = await page.evaluate(() => performance.timeOrigin);
    const durationMs = end - Math.min(timeOrigin, navStart);
    const isFull = (e) => e.type === 'full' || e.type === 2;
    const snapshot = events.find(isFull);
    const perMin = (x) => x / (durationMs / 60000);
    const metrics = {
      page: pageName, arm, run, label, url: page.url(), fetched_at: new Date(navStart).toISOString(),
      duration_ms: durationMs, events: events.length, full_snapshots: events.filter(isFull).length,
      raw_bytes_per_min: perMin(Buffer.byteLength(eventsJson)),
      gzip_bytes_per_min: perMin(gzipSync(eventsJson, { level: 6 }).length),
      snapshot_bytes: snapshot ? Buffer.byteLength(JSON.stringify(snapshot)) : 0,
      recorder_ms_per_min: perMin(metered.reduce((s, m) => s + m.totalMs, 0)),
      longest_recorder_ms: metered.reduce((s, m) => Math.max(s, m.longestMs), 0),
      recorder_calls: metered.reduce((s, m) => s + m.calls, 0),
      long_frames: top.longFrames, frames: top.frames,
      shots: shots.sort((a, b) => a.k - b.k),
    };
    if (REPLAYED_ARMS.has(arm)) writeFileSync(join(dir, 'events.json'), eventsJson);
    writeFileSync(join(dir, 'metrics.json'), JSON.stringify(metrics, null, 1));
    console.log(`${new Date().toISOString()} ${pageName}/${arm}/${run} events=${events.length} gz/min=${Math.round(metrics.gzip_bytes_per_min)} ms/min=${metrics.recorder_ms_per_min.toFixed(1)} long=${metrics.long_frames}`);
  } finally {
    await context.close();
  }
}

async function replayRun(browser, { page: pageName, arm, run }, out) {
  const dir = join(out, 'runs', pageName, arm, String(run));
  const metrics = JSON.parse(readFileSync(join(dir, 'metrics.json'), 'utf8'));
  const events = readFileSync(join(dir, 'events.json'), 'utf8');
  mkdirSync(join(dir, 'replay'), { recursive: true });
  const context = await browser.newContext(CONTEXT);
  try {
    const page = await context.newPage();
    await page.goto('http://127.0.0.1:8703/replay.html');
    const start = await page.evaluate(({ arm, events, viewport }) => {
      const parsed = JSON.parse(events);
      const root = document.getElementById('root');
      if (arm === 'own') {
        window.player = new window.OwnReplay(root, parsed, viewport);
        window.seek = (t) => window.player.seek(t);
        return window.player.start;
      }
      window.player = new window.rrwebReplay.Replayer(parsed, {
        root, mouseTail: false, showWarning: false, skipInactive: false, triggerFocus: false,
      });
      window.seek = (t) => window.player.pause(t);
      return parsed[0].timestamp;
    }, { arm, events, viewport: VIEWPORT });
    for (const shot of metrics.shots) {
      await page.evaluate((t) => window.seek(t), shot.ts - start);
      await sleep(SETTLE_MS);
      const png = await page.screenshot({ type: 'png', clip: { x: 0, y: 0, ...VIEWPORT }, animations: 'allow', caret: 'initial' });
      writeFileSync(join(dir, 'replay', `${String(shot.k).padStart(2, '0')}.png`), png);
    }
    console.log(`${new Date().toISOString()} replayed ${pageName}/${arm}/${run}`);
  } finally {
    await context.close();
  }
}

export function diffShare(aPath, bPath, outPath) {
  const a = PNG.sync.read(readFileSync(aPath));
  const b = PNG.sync.read(readFileSync(bPath));
  if (a.width !== b.width || a.height !== b.height) return 1;
  const diff = outPath ? new PNG({ width: a.width, height: a.height }) : null;
  const n = pixelmatch(a.data, b.data, diff ? diff.data : null, a.width, a.height, { threshold: 0.1, includeAA: false });
  if (outPath) writeFileSync(outPath, PNG.sync.write(diff));
  return n / (a.width * a.height);
}
const median = (xs) => {
  const s = [...xs].sort((x, y) => x - y);
  const m = s.length >> 1;
  return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
};

function listRuns(out) {
  const runs = [];
  const root = join(out, 'runs');
  for (const page of readdirSync(root)) for (const arm of readdirSync(join(root, page))) {
    for (const run of readdirSync(join(root, page, arm))) {
      if (existsSync(join(root, page, arm, run, 'metrics.json'))) runs.push({ page, arm, run: Number(run) });
    }
  }
  return runs;
}

function score(out, csvPath) {
  const header = 'page,arm,run,label,fidelity,raw_bytes_per_min,gzip_bytes_per_min,snapshot_bytes,recorder_ms_per_min,longest_recorder_ms,long_frames,frames,events,full_snapshots,duration_ms,fetched_at';
  const rows = [header];
  const shots = [];
  for (const { page, arm, run } of listRuns(out).sort((x, y) => `${x.page}${x.arm}`.localeCompare(`${y.page}${y.arm}`) || x.run - y.run)) {
    const dir = join(out, 'runs', page, arm, String(run));
    const m = JSON.parse(readFileSync(join(dir, 'metrics.json'), 'utf8'));
    let fidelity = '';
    if (REPLAYED_ARMS.has(arm) && existsSync(join(dir, 'replay'))) {
      const diffs = m.shots.map((s) => {
        const name = `${String(s.k).padStart(2, '0')}.png`;
        const d = diffShare(join(dir, 'live', name), join(dir, 'replay', name));
        shots.push({ page, arm, run, k: s.k, at: s.at, diff: d });
        return d;
      });
      fidelity = median(diffs).toFixed(5);
    }
    const f = (x, d = 1) => Number(x).toFixed(d);
    rows.push([page, arm, run, m.label, fidelity, f(m.raw_bytes_per_min, 0), f(m.gzip_bytes_per_min, 0), m.snapshot_bytes,
      f(m.recorder_ms_per_min, 2), f(m.longest_recorder_ms, 2), m.long_frames, m.frames, m.events, m.full_snapshots, m.duration_ms, m.fetched_at].join(','));
  }
  mkdirSync(dirname(csvPath), { recursive: true });
  writeFileSync(csvPath, rows.join('\n') + '\n');
  writeFileSync(csvPath.replace(/\.csv$/, '-shots.csv'), ['page,arm,run,k,at_ms,diff', ...shots.map((s) => `${s.page},${s.arm},${s.run},${s.k},${s.at},${s.diff.toFixed(5)}`)].join('\n') + '\n');
  console.log(`wrote ${rows.length - 1} rows to ${csvPath}`);
}

const args = Object.fromEntries(process.argv.slice(3).reduce((acc, a, i, all) => (a.startsWith('--') ? [...acc, [a.slice(2), all[i + 1]]] : acc), []));
const command = process.argv[2];
if (command === 'record' || command === 'replay') {
  const servers = serve();
  const out = args.out;
  mkdirSync(out, { recursive: true });
  const workers = Number(args.workers || 1);
  if (command === 'record') {
    const pages = args.pages ? args.pages.split(',') : Object.keys(PAGES);
    const arms = args.arms ? args.arms.split(',') : ARMS;
    const jobs = schedule(pages, arms, Number(args.runs || 10), Number(args.first || 0), Number(args.seed || 7115));
    appendFileSync(join(out, 'schedule.log'), `${new Date().toISOString()} start ${JSON.stringify(args)} jobs=${jobs.length}\n`);
    await pool(jobs, workers, (browser, job) => recordRun(browser, job, out, args.label || 'measured'));
    appendFileSync(join(out, 'schedule.log'), `${new Date().toISOString()} end\n`);
  } else {
    const jobs = listRuns(out).filter((r) => REPLAYED_ARMS.has(r.arm)
      && existsSync(join(out, 'runs', r.page, r.arm, String(r.run), 'events.json'))
      && (args.force || !existsSync(join(out, 'runs', r.page, r.arm, String(r.run), 'replay', '11.png'))));
    await pool(jobs, workers, (browser, job) => replayRun(browser, job, out));
  }
  servers.forEach((s) => s.close());
} else if (command === 'score') {
  score(args.out, args.csv);
}
