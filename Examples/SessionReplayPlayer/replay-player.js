// Rebuilds session replay frames from OTLP log records, format "wireframe" version 1.
// Works in a browser (window.ReplayPlayer) and in Node (module.exports).
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.ReplayPlayer = factory();
})(typeof self !== "undefined" ? self : this, function () {
  "use strict";

  const EVENTS = {
    snapshot: "session.replay.snapshot",
    mutation: "session.replay.mutation",
    resource: "session.replay.resource",
  };
  const SUPPORTED_VERSION = 1;

  function attributeValue(value) {
    if (!value) return undefined;
    if ("stringValue" in value) return value.stringValue;
    if ("intValue" in value) return Number(value.intValue);
    if ("doubleValue" in value) return value.doubleValue;
    if ("boolValue" in value) return value.boolValue;
    return undefined;
  }

  // Reads OTLP JSON: one ExportLogsServiceRequest per line, or one object, or an array of them.
  function parseOtlpLogs(text) {
    const requests = [];
    const trimmed = text.trim();
    if (!trimmed) return [];
    if (trimmed.startsWith("[")) requests.push(...JSON.parse(trimmed));
    else {
      for (const line of trimmed.split("\n")) if (line.trim()) requests.push(JSON.parse(line));
    }
    const records = [];
    for (const request of requests) {
      for (const resourceLogs of request.resourceLogs || []) {
        for (const scopeLogs of resourceLogs.scopeLogs || []) {
          for (const record of scopeLogs.logRecords || []) {
            const eventName = record.eventName;
            if (!eventName || !eventName.startsWith("session.replay.")) continue;
            const attributes = {};
            for (const kv of record.attributes || []) attributes[kv.key] = attributeValue(kv.value);
            const bodyText = record.body && record.body.stringValue;
            if (!bodyText) continue;
            let body;
            try { body = JSON.parse(bodyText); } catch (e) { continue; }
            if (body.v !== SUPPORTED_VERSION) continue;
            records.push({
              eventName,
              timeMs: Number(BigInt(record.timeUnixNano || "0") / 1000000n),
              sessionId: attributes["session.id"],
              sequence: attributes["session.replay.sequence"],
              bytes: bodyText.length,
              body,
            });
          }
        }
      }
    }
    return records;
  }

  function sessions(records) {
    const byId = new Map();
    for (const r of records) {
      const s = byId.get(r.sessionId) || { id: r.sessionId, records: 0, start: Infinity, end: -Infinity, bytes: 0 };
      s.records += 1; s.bytes += r.bytes;
      s.start = Math.min(s.start, r.timeMs); s.end = Math.max(s.end, r.timeMs);
      byId.set(r.sessionId, s);
    }
    return [...byId.values()].sort((a, b) => a.start - b.start);
  }

  function applyMutation(wireframes, body) {
    const removed = new Set(body.rm || []);
    let result = removed.size ? wireframes.filter((w) => !removed.has(w.id)) : wireframes.slice();
    for (const [previousId, wf] of body.add || []) {
      const index = previousId == null ? -1 : result.findIndex((w) => w.id === previousId);
      result.splice(index + 1, 0, wf);
    }
    if (body.up && body.up.length) {
      const position = new Map(result.map((w, i) => [w.id, i]));
      for (const update of body.up) {
        const index = position.get(update.id);
        if (index === undefined) continue;
        const merged = Object.assign({}, result[index]);
        for (const [key, value] of Object.entries(update)) {
          if (value === null) delete merged[key]; else merged[key] = value;
        }
        result[index] = merged;
      }
    }
    return result;
  }

  // Replays one session's records into the list of frames it shows, each with the time it appeared.
  function buildTimeline(records, sessionId) {
    const own = records
      .filter((r) => sessionId === undefined || r.sessionId === sessionId)
      .sort((a, b) => (a.sequence - b.sequence) || (a.timeMs - b.timeMs));
    const frames = [];
    const resources = new Map();
    const gaps = [];
    const scrollSamples = new Map();
    let state = null;
    let lastSequence = null;
    for (const record of own) {
      if (lastSequence !== null && record.sequence !== lastSequence + 1) gaps.push([lastSequence, record.sequence]);
      lastSequence = record.sequence;
      const body = record.body;
      if (record.eventName === EVENTS.resource) {
        resources.set(body.id, { mimeType: body.mt, width: body.w, height: body.h, data: body.d });
        continue;
      }
      if (record.eventName !== EVENTS.snapshot && record.eventName !== EVENTS.mutation) continue;
      const timeMs = body.ts || record.timeMs;
      for (const [id, t, x, y] of body.ss || []) {
        if (!scrollSamples.has(id)) scrollSamples.set(id, []);
        scrollSamples.get(id).push([t, x, y]);
      }
      if (record.eventName === EVENTS.snapshot) {
        state = { viewport: { width: body.vp[0], height: body.vp[1], scale: body.vp[2] }, screen: body.scr || null, wireframes: body.wf,
                  animations: body.an || [], scrolls: body.sc || [] };
      } else if (record.eventName === EVENTS.mutation) {
        if (!state) continue;
        state = {
          viewport: body.vp ? { width: body.vp[0], height: body.vp[1], scale: body.vp[2] } : state.viewport,
          screen: "scr" in body ? body.scr : state.screen,
          wireframes: (body.add || body.rm || body.up) ? applyMutation(state.wireframes, body) : state.wireframes,
          animations: state.animations.filter((a) => animationEnd(a) > timeMs).concat(body.an || []),
          scrolls: body.sc || state.scrolls,
        };
      }
      frames.push({
        timeMs: body.ts || record.timeMs,
        kind: record.eventName === EVENTS.snapshot ? "snapshot" : "mutation",
        sequence: record.sequence,
        bytes: record.bytes,
        touches: body.tch || [],
        stats: body.st || null,
        ...state,
      });
    }
    for (const samples of scrollSamples.values()) samples.sort((a, b) => a[0] - b[0]);
    return { frames, resources, gaps, scrollSamples };
  }

  // When a declared animation stops changing; never for one that repeats forever.
  function animationEnd(a) {
    if (a.rc === -1) return Infinity;
    return a.b + a.d * Math.max(1, a.rc || 1) * (a.ar ? 2 : 1);
  }

  function bezier(tf, u) {
    const [x1, y1, x2, y2] = tf;
    const at = (a, b, s) => 3 * a * s * (1 - s) * (1 - s) + 3 * b * s * s * (1 - s) + s * s * s;
    let lo = 0, hi = 1, s = u;
    for (let i = 0; i < 30; i += 1) {
      const x = at(x1, x2, s);
      if (Math.abs(x - u) < 1e-5) break;
      if (x < u) lo = s; else hi = s;
      s = (lo + hi) / 2;
    }
    return at(y1, y2, s);
  }

  // Core Animation's spring from 0 to 1, t in seconds: a damped oscillator with initial velocity v0.
  function spring([mass, stiffness, damping, v0], t) {
    const w0 = Math.sqrt(stiffness / mass);
    const zeta = damping / (2 * Math.sqrt(stiffness * mass));
    if (zeta < 1) {
      const wd = w0 * Math.sqrt(1 - zeta * zeta);
      return 1 - Math.exp(-zeta * w0 * t) * (Math.cos(wd * t) + ((zeta * w0 - v0) / wd) * Math.sin(wd * t));
    }
    if (zeta === 1) return 1 - Math.exp(-w0 * t) * (1 + (w0 - v0) * t);
    const root = Math.sqrt(zeta * zeta - 1);
    const r1 = -w0 * (zeta - root), r2 = -w0 * (zeta + root);
    const c1 = (-v0 - r2) / (r1 - r2);
    return 1 - (c1 * Math.exp(r1 * t) + (1 - c1) * Math.exp(r2 * t));
  }

  // A declared animation's value at timeMs, clamped to its active span.
  function animationValue(a, timeMs) {
    const iterations = a.rc === -1 ? Infinity : Math.max(1, a.rc || 1);
    const span = iterations * (a.ar ? 2 : 1);
    let local = a.d > 0 ? (timeMs - a.b) / a.d : 1;
    local = Math.max(0, Math.min(span, local));
    let k = Math.floor(local), u = local - k;
    if (local === span && span > 0 && Number.isFinite(span)) { k = span - 1; u = 1; }
    if (a.ar && k % 2 === 1) u = 1 - u;
    const e = a.sp ? spring(a.sp, (u * a.d) / 1000) : a.tf ? bezier(a.tf, u) : u;
    if (a.kf) {
      const times = a.kt || a.kf.map((_, i) => i / (a.kf.length - 1));
      let i = 0;
      while (i < times.length - 2 && e > times[i + 1]) i += 1;
      const w = times[i + 1] > times[i] ? (e - times[i]) / (times[i + 1] - times[i]) : 1;
      return a.kf[i].map((v, j) => v + (a.kf[i + 1][j] - v) * Math.max(0, Math.min(1, w)));
    }
    return a.from.map((v, j) => v + (a.to[j] - v) * e);
  }

  function rgba(color) {
    const v = parseInt(color.slice(0, 6), 16);
    return [(v >> 16) & 255, (v >> 8) & 255, v & 255, color.length > 6 ? parseInt(color.slice(6, 8), 16) : 255];
  }

  function toHex(c) {
    const b = (v) => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, "0");
    return b(c[0]) + b(c[1]) + b(c[2]) + (Math.round(c[3]) >= 255 ? "" : b(c[3]));
  }

  function inside(clip, frame) {
    return clip[0] >= frame[0] && clip[1] >= frame[1] && clip[0] + clip[2] <= frame[0] + frame[2] && clip[1] + clip[3] <= frame[1] + frame[3];
  }

  // `layer` is the frame of the range's first wireframe, the animated layer; clips inside it move with it.
  function applyAnimation(wf, a, now, then, layer) {
    const f = wf.f.slice();
    if (a.kp === "position" || a.kp === "transform.translation") {
      const dx = now[0] - then[0], dy = now[1] - then[1];
      f[0] += dx; f[1] += dy;
      const cl = wf.cl && layer && inside(wf.cl, layer) ? [wf.cl[0] + dx, wf.cl[1] + dy, wf.cl[2], wf.cl[3]] : wf.cl;
      return { ...wf, f, cl };
    }
    if (a.kp === "opacity") {
      if (Math.abs(then[0]) < 1e-3) return wf;
      return { ...wf, op: Math.max(0, Math.min(1, (wf.op === undefined ? 1 : wf.op) * (now[0] / then[0]))) };
    }
    if (a.kp === "transform.scale") {
      const o = a.o || [f[0] + f[2] / 2, f[1] + f[3] / 2];
      const sx = Math.abs(then[0]) < 1e-3 ? 1 : now[0] / then[0], sy = Math.abs(then[1]) < 1e-3 ? 1 : now[1] / then[1];
      return { ...wf, f: [o[0] + (f[0] - o[0]) * sx, o[1] + (f[1] - o[1]) * sy, f[2] * sx, f[3] * sy] };
    }
    if (a.kp === "bounds.size") {
      const dw = now[0] - then[0], dh = now[1] - then[1];
      return { ...wf, f: [f[0] - dw / 2, f[1] - dh / 2, f[2] + dw, f[3] + dh] };
    }
    if (a.kp === "backgroundColor" && wf.bg) {
      const c = rgba(wf.bg);
      return { ...wf, bg: toHex(c.map((v, j) => v + now[j] - then[j])) };
    }
    if (a.kp === "cornerRadius") return { ...wf, cr: Math.max(0, (wf.cr || 0) + now[0] - then[0]) };
    return wf;
  }

  function scrollOffsetAt(samples, timeMs) {
    let lo = 0, hi = samples.length - 1, found = -1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      if (samples[mid][0] <= timeMs) { found = mid; lo = mid + 1; } else hi = mid - 1;
    }
    if (found < 0) return null;
    const a = samples[found], b = samples[found + 1];
    if (!b) return a;
    const w = (timeMs - a[0]) / Math.max(1, b[0] - a[0]);
    return [timeMs, a[1] + (b[1] - a[1]) * w, a[2] + (b[2] - a[2]) * w];
  }

  // The frame on screen at timeMs, with declared animations and sampled scroll offsets played
  // forward from the last record. Records without them step, as frameAt does.
  function composeAt(timeline, timeMs) {
    const frame = frameAt(timeline, timeMs);
    if (!frame) return null;
    const animations = (frame.animations || []);
    const scrolls = frame.scrolls || [];
    if (!animations.length && !scrolls.length) return frame;
    let wireframes = frame.wireframes;
    const indexOf = new Map(wireframes.map((wf, i) => [wf.id, i]));
    const edit = (first, last, change) => {
      const i0 = indexOf.get(first), i1 = indexOf.get(last);
      if (i0 === undefined || i1 === undefined || i1 < i0) return;
      if (wireframes === frame.wireframes) wireframes = wireframes.slice();
      for (let i = i0; i <= i1; i += 1) wireframes[i] = change(wireframes[i]);
    };
    for (const [id, first, last, x, y] of scrolls) {
      const offset = scrollOffsetAt((timeline.scrollSamples && timeline.scrollSamples.get(id)) || [], timeMs);
      if (!offset || offset[0] <= frame.timeMs) continue;
      const dx = x - offset[1], dy = y - offset[2];
      if (dx || dy) edit(first, last, (wf) => ({ ...wf, f: [wf.f[0] + dx, wf.f[1] + dy, wf.f[2], wf.f[3]] }));
    }
    for (const a of animations) {
      if (!a.from && !a.kf) continue;
      const now = animationValue(a, timeMs), then = animationValue(a, frame.timeMs);
      const layer = indexOf.has(a.id) ? frame.wireframes[indexOf.get(a.id)].f : null;
      edit(a.id, a.n === undefined ? a.id : a.n, (wf) => applyAnimation(wf, a, now, then, layer));
    }
    return { ...frame, wireframes };
  }

  function frameAt(timeline, timeMs) {
    let lo = 0, hi = timeline.frames.length - 1, found = -1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      if (timeline.frames[mid].timeMs <= timeMs) { found = mid; lo = mid + 1; } else hi = mid - 1;
    }
    return found < 0 ? null : timeline.frames[found];
  }

  function touchesNear(timeline, timeMs, windowMs) {
    const out = [];
    for (const frame of timeline.frames) {
      for (const t of frame.touches) if (t[0] <= timeMs && t[0] > timeMs - windowMs) out.push(t);
    }
    return out;
  }

  function hex(color, fallback) {
    if (!color) return fallback;
    if (color.length === 6) return "#" + color;
    const a = parseInt(color.slice(6, 8), 16) / 255;
    return `rgba(${parseInt(color.slice(0, 2), 16)},${parseInt(color.slice(2, 4), 16)},${parseInt(color.slice(4, 6), 16)},${a.toFixed(3)})`;
  }

  function roundRect(ctx, x, y, w, h, r) {
    r = Math.max(0, Math.min(r || 0, w / 2, h / 2));
    ctx.beginPath();
    ctx.moveTo(x + r, y);
    ctx.arcTo(x + w, y, x + w, y + h, r);
    ctx.arcTo(x + w, y + h, x, y + h, r);
    ctx.arcTo(x, y + h, x, y, r);
    ctx.arcTo(x, y, x + w, y, r);
    ctx.closePath();
  }

  function wrap(ctx, text, width) {
    const lines = [];
    const emit = (line) => {
      while (line.length > 1 && ctx.measureText(line).width > width) {
        let cut = line.length - 1;
        while (cut > 1 && ctx.measureText(line.slice(0, cut)).width > width) cut--;
        lines.push(line.slice(0, cut));
        line = line.slice(cut);
      }
      lines.push(line);
    };
    for (const paragraph of String(text).split("\n")) {
      let line = "";
      for (const word of paragraph.split(/(\s+)/)) {
        const next = line + word;
        if (!line || ctx.measureText(next).width <= width) { line = next; continue; }
        emit(line.trimEnd());
        line = word.trimStart();
      }
      emit(line);
    }
    return lines;
  }

  const FONT = '-apple-system, "SF Pro Text", "Helvetica Neue", Inter, Helvetica, Arial, sans-serif';

  // Draws one frame. `options.images` maps resource ids to drawable images; `options.touches`
  // lists [timeMs, phase, x, y] samples to mark.
  function render(ctx, frame, options) {
    options = options || {};
    const scale = options.scale || 1;
    const vp = frame.viewport;
    ctx.save();
    ctx.scale(scale, scale);
    ctx.fillStyle = "#ffffff";
    ctx.fillRect(0, 0, vp.width, vp.height);
    for (const wf of frame.wireframes) {
      const [x, y, w, h] = wf.f;
      ctx.save();
      if (wf.cl) { ctx.beginPath(); ctx.rect(wf.cl[0], wf.cl[1], wf.cl[2], wf.cl[3]); ctx.clip(); }
      ctx.globalAlpha = wf.op === undefined ? 1 : wf.op;
      if (wf.k === "s") {
        if (wf.bg) { ctx.fillStyle = hex(wf.bg); roundRect(ctx, x, y, w, h, wf.cr); ctx.fill(); }
        if (wf.bw && wf.bc) { ctx.strokeStyle = hex(wf.bc); ctx.lineWidth = wf.bw; roundRect(ctx, x, y, w, h, wf.cr); ctx.stroke(); }
      } else if (wf.k === "t" && wf.t) {
        drawText(ctx, wf, x, y, w, h);
      } else if (wf.k === "i") {
        const image = wf.im && options.images && options.images.get(wf.im);
        if (image) drawImage(ctx, image, x, y, w, h, wf.lb);
        else if (wf.lb === "icon") { ctx.fillStyle = hex(wf.bg, "#8e8e93"); roundRect(ctx, x + w * 0.15, y + h * 0.15, w * 0.7, h * 0.7, Math.min(w, h) * 0.2); ctx.fill(); }
        else placeholder(ctx, x, y, w, h, "#e5e5ea", null, true);
      } else if (wf.k === "p") {
        placeholder(ctx, x, y, w, h, "#e5e5ea", wf.lb || "hidden", true);
      } else if (wf.k === "k") {
        placeholder(ctx, x, y, w, h, hex(wf.bg, "#d1d4db"), "keyboard", false);
      }
      ctx.restore();
    }
    for (const t of options.touches || []) {
      ctx.beginPath();
      ctx.arc(t[2], t[3], 14, 0, Math.PI * 2);
      ctx.fillStyle = "rgba(0,114,178,0.35)";
      ctx.strokeStyle = "#0072B2";
      ctx.lineWidth = 2;
      ctx.fill(); ctx.stroke();
    }
    ctx.restore();
  }

  function drawText(ctx, wf, x, y, w, h) {
    const t = wf.t;
    const size = t.s || 17;
    ctx.font = `${t.b ? "600 " : ""}${size}px ${FONT}`;
    ctx.textBaseline = "middle";
    const color = hex(t.c, "#000000");
    const lineHeight = size * 1.2;
    if (t.v === undefined) {
      // Masked: one bar per line the text would take, as wide as its characters.
      const charWidth = size * 0.5;
      let remaining = (t.m || 0) * charWidth;
      const lines = Math.max(1, Math.min(Math.ceil(remaining / Math.max(1, w)), Math.floor(h / lineHeight) || 1));
      let top = t.top ? y + 4 : y + (h - lines * lineHeight) / 2;
      ctx.fillStyle = "rgba(142,142,147,0.45)";
      for (let i = 0; i < lines; i++) {
        const width = Math.min(w, remaining);
        const left = t.a === "c" ? x + (w - width) / 2 : t.a === "r" ? x + w - width : x;
        roundRect(ctx, left, top + i * lineHeight + lineHeight * 0.2, width, lineHeight * 0.6, 3);
        ctx.fill();
        remaining -= width;
      }
      return;
    }
    ctx.fillStyle = color;
    ctx.textAlign = t.a === "c" ? "center" : t.a === "r" ? "right" : "left";
    const anchor = t.a === "c" ? x + w / 2 : t.a === "r" ? x + w : x;
    // "ln" absent means one line, as a UILabel; 0 means no limit.
    const maxLines = t.ln === undefined ? 1 : t.ln;
    const lines = maxLines === 1 ? [String(t.v).replace(/\n/g, " ")] : wrap(ctx, t.v, w + 1);
    const fit = Math.max(1, Math.floor((h + size * 0.3) / lineHeight));
    const limit = maxLines === 0 ? fit : Math.min(maxLines, fit);
    if (limit === 1 && !t.top) lines.splice(0, lines.length, String(t.v).replace(/\n/g, " "));
    const shown = t.top ? lines : lines.slice(0, limit);
    let top = t.top ? y + 8 : y + (h - shown.length * lineHeight) / 2;
    shown.forEach((line, i) => ctx.fillText(line, anchor, top + lineHeight * (i + 0.5)));
  }

  // "fill" crops to the frame and "fit" letterboxes, as UIKit's aspect content modes; otherwise stretch.
  function drawImage(ctx, image, x, y, w, h, mode) {
    const iw = image.width, ih = image.height;
    if (mode !== "fill" && mode !== "fit") return ctx.drawImage(image, x, y, w, h);
    const scale = mode === "fill" ? Math.max(w / iw, h / ih) : Math.min(w / iw, h / ih);
    const dw = iw * scale, dh = ih * scale;
    ctx.save();
    ctx.beginPath(); ctx.rect(x, y, w, h); ctx.clip();
    ctx.drawImage(image, x + (w - dw) / 2, y + (h - dh) / 2, dw, dh);
    ctx.restore();
  }

  function placeholder(ctx, x, y, w, h, fill, label, cross) {
    ctx.fillStyle = fill;
    ctx.fillRect(x, y, w, h);
    if (cross) {
      ctx.strokeStyle = "rgba(0,0,0,0.12)";
      ctx.lineWidth = 1;
      ctx.beginPath(); ctx.moveTo(x, y); ctx.lineTo(x + w, y + h); ctx.moveTo(x + w, y); ctx.lineTo(x, y + h); ctx.stroke();
    }
    if (label && w > 40 && h > 16) {
      ctx.fillStyle = "#6e6e73";
      ctx.font = `13px ${FONT}`;
      ctx.textAlign = "center"; ctx.textBaseline = "middle";
      ctx.fillText(label, x + w / 2, y + h / 2);
    }
  }

  return { EVENTS, parseOtlpLogs, sessions, buildTimeline, applyMutation, frameAt, composeAt, animationValue, touchesNear, render };
});
