#!/usr/bin/env node
// Dumps replay wireframes as JSON for the Python scorer, laid out by the viewer's own renderer: the
// @otel-session-replay/core build next to $V1_BIN (eval/ci/setup.sh), at the commit baseline.json names.
//
//   node eval/wireframes.js logs.jsonl --all              every frame of the timeline
//   node eval/wireframes.js logs.jsonl --at t1,t2,...     the frame shown at each epoch-ms time
//   options: --session id, --out file.json (default stdout)
//
// Each wireframe carries kind k, frame f=[x,y,w,h] in points, clip cl, the visible rect vis
// (frame ∩ clip ∩ viewport), text t.v, and for text the lines the viewer draws with their glyph
// boxes. A line's visible fraction vf is the part of its box inside the clip the viewer draws it in
// (clip ∩ viewport, not the frame: text that overflows its frame is painted past it) that later
// opaque wireframes in paint order don't paint over; oq marks a visible wireframe that paints its rect opaque.
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const { createCanvas, GlobalFonts } = require("@napi-rs/canvas");
const Player = require(path.join(__dirname, "..", "replay-player.js"));

for (const dir of ["/usr/share/fonts/opentype/inter", "/usr/share/fonts/truetype/inter"]) {
  if (fs.existsSync(dir)) GlobalFonts.loadFontsFromDir(dir);
}

function intersect(a, b) {
  if (!a || !b) return null;
  const x0 = Math.max(a[0], b[0]), y0 = Math.max(a[1], b[1]);
  const x1 = Math.min(a[0] + a[2], b[0] + b[2]), y1 = Math.min(a[1] + a[3], b[1] + b[3]);
  return x1 > x0 && y1 > y0 ? [x0, y0, x1 - x0, y1 - y0] : null;
}

function area(r) { return r ? r[2] * r[3] : 0; }

function alpha(color) {
  return color.length === 8 ? parseInt(color.slice(6, 8), 16) / 255 : 1;
}

function paintsOpaque(wf) {
  if ((wf.op === undefined ? 1 : wf.op) < 0.99 || wf.rot) return false;
  if (wf.k === "p" || wf.k === "k") return true;
  if (wf.k === "i") return !wf.im && wf.lb !== "icon";
  return wf.k === "s" && !!wf.bg && alpha(wf.bg) >= 0.99 && !wf.gr && !wf.pa;
}

function coveredArea(box, covers) {
  const parts = covers.map((c) => intersect(box, c)).filter(Boolean);
  if (!parts.length) return 0;
  const xs = [...new Set(parts.flatMap((r) => [r[0], r[0] + r[2]]))].sort((a, b) => a - b);
  let total = 0;
  for (let i = 0; i + 1 < xs.length; i++) {
    const spans = parts.filter((r) => r[0] <= xs[i] && r[0] + r[2] >= xs[i + 1])
      .map((r) => [r[1], r[1] + r[3]]).sort((a, b) => a[0] - b[0]);
    let height = 0, bottom = -Infinity;
    for (const [y0, y1] of spans) {
      const top = Math.max(y0, bottom);
      if (y1 > top) { height += y1 - top; bottom = y1; }
    }
    total += (xs[i + 1] - xs[i]) * height;
  }
  return total;
}

function union(boxes) {
  if (!boxes.length) return null;
  const x0 = Math.min(...boxes.map((b) => b[0])), y0 = Math.min(...boxes.map((b) => b[1]));
  const x1 = Math.max(...boxes.map((b) => b[0] + b[2])), y1 = Math.max(...boxes.map((b) => b[1] + b[3]));
  return [x0, y0, x1 - x0, y1 - y0];
}

function transformed(rect, m) {
  const [x, y, w, h] = rect;
  const corners = [[x, y], [x + w, y], [x, y + h], [x + w, y + h]]
    .map(([px, py]) => [m.a * px + m.c * py + m.e, m.b * px + m.d * py + m.f]);
  const xs = corners.map((p) => p[0]), ys = corners.map((p) => p[1]);
  return [Math.min(...xs), Math.min(...ys), Math.max(...xs) - Math.min(...xs), Math.max(...ys) - Math.min(...ys)];
}

// A canvas that records, instead of painting, every string the viewer's drawWireframe draws: its glyph
// box in screen points after the current transform, and the clip rect in force.
function recordingCanvas() {
  const ctx = createCanvas(1, 1).getContext("2d");
  const original = {};
  for (const name of ["save", "restore", "beginPath", "rect", "clip", "moveTo", "lineTo", "quadraticCurveTo", "bezierCurveTo", "arc", "arcTo"]) {
    original[name] = ctx[name].bind(ctx);
  }
  const state = { clip: null, stack: [], path: [], calls: [] };
  const extend = (...points) => {
    for (let i = 0; i + 1 < points.length; i += 2) state.path.push(transformed([points[i], points[i + 1], 0, 0], ctx.getTransform()));
  };
  ctx.save = () => { state.stack.push(state.clip); original.save(); };
  ctx.restore = () => { state.clip = state.stack.pop(); original.restore(); };
  ctx.beginPath = () => { state.path = []; original.beginPath(); };
  ctx.rect = (x, y, w, h) => { state.path.push(transformed([x, y, w, h], ctx.getTransform())); original.rect(x, y, w, h); };
  ctx.moveTo = (x, y) => { extend(x, y); original.moveTo(x, y); };
  ctx.lineTo = (x, y) => { extend(x, y); original.lineTo(x, y); };
  ctx.quadraticCurveTo = (...a) => { extend(...a); original.quadraticCurveTo(...a); };
  ctx.bezierCurveTo = (...a) => { extend(...a); original.bezierCurveTo(...a); };
  ctx.arcTo = (x1, y1, x2, y2, r) => { extend(x1, y1, x2, y2); original.arcTo(x1, y1, x2, y2, r); };
  ctx.arc = (x, y, r, ...rest) => { extend(x - r, y - r, x + r, y + r); original.arc(x, y, r, ...rest); };
  // A path clip counts by its bounding box: text inside a rounded or shaped mask's box counts as inside it.
  ctx.clip = (...args) => { state.clip = intersect(state.clip, union(state.path)); original.clip(...args); };
  ctx.fillText = (text, x, y) => {
    const m = ctx.measureText(text);
    const box = [x - m.actualBoundingBoxLeft, y - m.actualBoundingBoxAscent,
                 m.actualBoundingBoxLeft + m.actualBoundingBoxRight, m.actualBoundingBoxAscent + m.actualBoundingBoxDescent];
    const t = ctx.getTransform();
    state.calls.push({ text: String(text), box: transformed(box, t), clip: state.clip, baseline: t.b * x + t.d * y + t.f });
  };
  return { ctx, state };
}

let core, drawWireframe, canvas;

// The lines the viewer draws for one text wireframe: drawWireframe's fillText calls, with a line's
// colour-run pieces joined back into one line.
function textLines(wf, screen, covers) {
  if (!wf.t || wf.t.v === undefined || wf.t.v === null) return [];
  const { ctx, state } = canvas;
  ctx.resetTransform();
  state.clip = screen;
  state.stack = [];
  state.calls = [];
  drawWireframe(ctx, wf, undefined, {});
  const lines = [];
  for (const call of state.calls) {
    const last = lines[lines.length - 1];
    if (last && Math.abs(last.baseline - call.baseline) < 0.5 && last.clip === call.clip && call.box[0] >= last.box[0] + last.box[2] - 1) {
      last.text += call.text;
      last.box = union([last.box, call.box]);
    } else lines.push(Object.assign({}, call));
  }
  return lines.filter((l) => l.text.trim()).map(({ text, box, clip }) => {
    const shownPart = intersect(box, clip);
    const shown = shownPart ? area(shownPart) - coveredArea(shownPart, covers) : 0;
    return { s: text, b: box.map((v) => +v.toFixed(2)), vf: area(box) ? +(shown / area(box)).toFixed(3) : 0,
             shown: shownPart };
  });
}

function describe(frame, index, records) {
  const vp = frame.viewport;
  const screen = [0, 0, vp.width, vp.height];
  const visible = frame.wireframes.map((wf) => intersect(intersect(wf.f, wf.cl || wf.f), screen));
  const opaque = frame.wireframes.map((wf, i) => (visible[i] && paintsOpaque(wf) ? visible[i] : null));
  const wireframes = frame.wireframes.map((wf, index) => {
    const vis = visible[index];
    const out = { id: wf.id, k: wf.k, f: wf.f, vis };
    if (opaque[index]) out.oq = 1;
    if (wf.cl) out.cl = wf.cl;
    for (const key of ["bg", "bw", "bc", "op", "lb", "im"]) if (wf[key] !== undefined) out[key] = wf[key];
    if (wf.k === "t" && wf.t) {
      out.t = { v: wf.t.v, s: wf.t.s, m: wf.t.m };
      const lines = textLines(wf, screen, opaque.slice(index + 1).filter(Boolean));
      out.tb = union(lines.filter((l) => l.vf >= 0.5 && l.shown).map((l) => l.shown));
      if (out.tb) out.tb = out.tb.map((v) => +v.toFixed(2));
      out.lines = lines.map(({ shown, ...line }) => line);
    }
    return out;
  });
  const sig = crypto.createHash("md5")
    .update(JSON.stringify([frame.screen, vp, frame.wireframes])).digest("hex").slice(0, 16);
  const raw = records.get(`${frame.timeMs}|${frame.sequence}`) || {};
  return { index, timeMs: frame.timeMs, sequence: frame.sequence, kind: frame.kind, screen: frame.screen,
           viewport: [vp.width, vp.height, vp.scale], touches: raw.touches || [], stats: raw.stats || null, sig, wireframes };
}

function coreDist() {
  const bin = process.env.V1_BIN;
  if (!bin || !fs.existsSync(bin)) {
    console.error("wireframes.js lays text out with the viewer's renderer: set V1_BIN to its bin/otel-session-replay.mjs (eval/ci/setup.sh)");
    process.exit(2);
  }
  return path.join(path.dirname(fs.realpathSync(bin)), "..", "dist");
}

async function main() {
  const [input, ...rest] = process.argv.slice(2);
  const option = (name) => { const i = rest.indexOf(name); return i >= 0 ? rest[i + 1] : undefined; };
  if (!input || (!rest.includes("--all") && !option("--at"))) {
    console.error("usage: wireframes.js <logs.jsonl> (--all | --at t1,t2,...) [--session id] [--out file]");
    process.exit(2);
  }
  const dist = coreDist();
  core = await import(path.join(dist, "index.js"));
  ({ drawWireframe } = await import(path.join(dist, "render.js")));
  canvas = recordingCanvas();
  const text = fs.readFileSync(input, "utf8");
  const records = core.toReplayRecords(core.parseOtlpJson(text));
  const sessions = core.listSessions(records);
  let result;
  if (!sessions.length) result = { sessionId: null, sessions: [], frames: [] };
  else {
    const sessionId = option("--session") || sessions[sessions.length - 1].id;
    const timeline = core.buildTimeline(records, sessionId);
    const playerFrames = Player.buildTimeline(Player.parseOtlpLogs(text), sessionId).frames;
    const raw = new Map(playerFrames.map((f) => [`${f.timeMs}|${f.sequence}`, f]));
    let frames;
    if (rest.includes("--all")) {
      let previous = null;
      frames = timeline.frames.map((f, i) => {
        const d = describe(f, i, raw);
        d.changed = d.sig !== previous;
        previous = d.sig;
        return d;
      });
    } else {
      frames = option("--at").split(",").map(Number).map((t) => {
        const i = core.frameIndexAt(timeline, t);
        return i >= 0 ? Object.assign({ atMs: t }, describe(timeline.frames[i], i, raw)) : { atMs: t, index: null };
      });
    }
    result = { sessionId, sessions, gaps: timeline.gaps, frames };
  }
  const out = JSON.stringify(result);
  if (option("--out")) fs.writeFileSync(option("--out"), out); else process.stdout.write(out + "\n");
}

main();
