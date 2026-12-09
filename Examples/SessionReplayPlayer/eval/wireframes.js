#!/usr/bin/env node
// Dumps replay wireframes as JSON for the Python scorer, reusing replay-player.js.
//
//   node eval/wireframes.js logs.jsonl --all              every frame of the timeline
//   node eval/wireframes.js logs.jsonl --at t1,t2,...     the frame shown at each epoch-ms time
//   options: --session id, --out file.json (default stdout)
//
// Each wireframe carries kind k, frame f=[x,y,w,h] in points, clip cl, the visible rect vis
// (frame ∩ clip ∩ viewport), text t.v, and for text the lines replay draws with their glyph
// boxes as ReplayPlayer.render lays them out. A line's visible fraction vf excludes the parts that
// later opaque wireframes in paint order paint over; oq marks a visible wireframe that paints its rect opaque.
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const { createCanvas } = require("@napi-rs/canvas");
const Player = require(path.join(__dirname, "..", "replay-player.js"));

// Text layout comes from ReplayPlayer.render itself: each text wireframe is drawn alone on a 1x1
// canvas whose fillText records the string, position, font and glyph metrics instead of painting.
const ctx = createCanvas(1, 1).getContext("2d");
let recorded = null;
ctx.fillText = (text, x, y) => {
  if (recorded) recorded.push({ text: String(text), x, y, m: ctx.measureText(text) });
};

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

function textLines(frame, wf, visible, covers) {
  if (!wf.t || wf.t.v === undefined || wf.t.v === null) return [];
  recorded = [];
  Player.render(ctx, Object.assign({}, frame, { wireframes: [wf] }), { scale: 1, touches: [] });
  const calls = recorded;
  recorded = null;
  return calls.filter((c) => c.text.trim()).map(({ text, x, y, m }) => {
    const box = [x - m.actualBoundingBoxLeft, y - m.actualBoundingBoxAscent,
                 m.actualBoundingBoxLeft + m.actualBoundingBoxRight, m.actualBoundingBoxAscent + m.actualBoundingBoxDescent];
    const shownPart = intersect(box, visible);
    const shown = shownPart ? area(shownPart) - coveredArea(shownPart, covers) : 0;
    return { s: text, b: box.map((v) => +v.toFixed(2)), vf: area(box) ? +(shown / area(box)).toFixed(3) : 0 };
  });
}

function union(boxes) {
  if (!boxes.length) return null;
  const x0 = Math.min(...boxes.map((b) => b[0])), y0 = Math.min(...boxes.map((b) => b[1]));
  const x1 = Math.max(...boxes.map((b) => b[0] + b[2])), y1 = Math.max(...boxes.map((b) => b[1] + b[3]));
  return [x0, y0, x1 - x0, y1 - y0].map((v) => +v.toFixed(2));
}

function describe(frame, index) {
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
      out.lines = vis ? textLines(frame, wf, vis, opaque.slice(index + 1).filter((r) => r && intersect(r, vis))) : [];
      out.tb = union(out.lines.filter((l) => l.vf >= 0.5).map((l) => intersect(l.b, vis)).filter(Boolean));
    }
    return out;
  });
  const sig = crypto.createHash("md5")
    .update(JSON.stringify([frame.screen, vp, frame.wireframes])).digest("hex").slice(0, 16);
  return { index, timeMs: frame.timeMs, sequence: frame.sequence, kind: frame.kind, screen: frame.screen,
           viewport: [vp.width, vp.height, vp.scale], touches: frame.touches || [], stats: frame.stats, sig, wireframes };
}

function main() {
  const [input, ...rest] = process.argv.slice(2);
  const option = (name) => { const i = rest.indexOf(name); return i >= 0 ? rest[i + 1] : undefined; };
  if (!input || (!rest.includes("--all") && !option("--at"))) {
    console.error("usage: wireframes.js <logs.jsonl> (--all | --at t1,t2,...) [--session id] [--out file]");
    process.exit(2);
  }
  const records = Player.parseOtlpLogs(fs.readFileSync(input, "utf8"));
  const sessions = Player.sessions(records);
  let result;
  if (!sessions.length) result = { sessionId: null, sessions: [], frames: [] };
  else {
    const sessionId = option("--session") || sessions[sessions.length - 1].id;
    const timeline = Player.buildTimeline(records, sessionId);
    const indexOf = new Map(timeline.frames.map((f, i) => [f, i]));
    let frames;
    if (rest.includes("--all")) {
      let previous = null;
      frames = timeline.frames.map((f, i) => {
        const d = describe(f, i);
        d.changed = d.sig !== previous;
        previous = d.sig;
        return d;
      });
    } else {
      frames = option("--at").split(",").map(Number).map((t) => {
        const f = Player.frameAt(timeline, t);
        return f ? Object.assign({ atMs: t }, describe(f, indexOf.get(f))) : { atMs: t, index: null };
      });
    }
    result = { sessionId, sessions, gaps: timeline.gaps, frames };
  }
  const text = JSON.stringify(result);
  if (option("--out")) fs.writeFileSync(option("--out"), text); else process.stdout.write(text + "\n");
}

main();
