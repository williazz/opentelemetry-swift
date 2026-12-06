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
      if (record.eventName === EVENTS.snapshot) {
        state = { viewport: { width: body.vp[0], height: body.vp[1], scale: body.vp[2] }, screen: body.scr || null, wireframes: body.wf };
      } else if (record.eventName === EVENTS.mutation) {
        if (!state) continue;
        state = {
          viewport: body.vp ? { width: body.vp[0], height: body.vp[1], scale: body.vp[2] } : state.viewport,
          screen: "scr" in body ? body.scr : state.screen,
          wireframes: (body.add || body.rm || body.up) ? applyMutation(state.wireframes, body) : state.wireframes,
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
    return { frames, resources, gaps };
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

  return { EVENTS, parseOtlpLogs, sessions, buildTimeline, applyMutation, frameAt, touchesNear, render };
});
