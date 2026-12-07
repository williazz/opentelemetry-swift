// Recording-beside-replay view for the capture-hole study: one run's Revyl recording beside its replay, or
// two runs (before and after) on one clock, with each run's walk gaps marked. Needs replay-player.js loaded as ReplayPlayer for the
// step viewer, and the V1 core build in v1/ for the V1 tween, and for its motion models when the build has them.
// An entry is {app, before, after}, shown as sides (default both; ["after"] for one pair); each run is {id, label, sessionId, logs, video, videoStartEpochMs,
// endEpochMs, taps, walks, holes: [{startMs, endMs, sdkMs}], longestWalkGapMs} from demo/build_holes.py.
const HOLE_MS = 1000, SYNC_SEEK_S = 0.25, FRAME_CALLBACKS = "requestVideoFrameCallback" in HTMLVideoElement.prototype;
const VERMILION = "#D55E00", BLUE = "#0072B2";

const STYLE = `
[hidden] { display: none !important; }
.pv { display: flex; flex-direction: column; gap: 10px; }
.pv-row { display: flex; gap: 12px; align-items: center; flex-wrap: wrap; }
.pv-grid { display: flex; gap: 24px; align-items: flex-start; }
.pv-pair { display: flex; gap: 8px; align-items: flex-start; padding: 8px; border-radius: 14px; }
.pv-pair.before { background: #E69F0014; } .pv-pair.after { background: #0072B214; }
.pv figure { margin: 0; display: flex; flex-direction: column; gap: 4px; }
.pv figcaption { color: #888; font-size: 12px; max-width: 34ch; }
.pv figcaption b { color: CanvasText; }
.pv video, .pv .pv-stage { border: 1px solid #8884; border-radius: 20px; overflow: hidden; background: #fff; display: block; }
.pv .pv-status { font-variant-numeric: tabular-nums; color: #888; font-size: 12px; max-width: 34ch; min-height: 3em; }
.pv .pv-status.hole { color: ${VERMILION}; font-weight: 600; }
.pv .pv-track { display: flex; flex-direction: column; gap: 2px; }
.pv input[type=range] { width: 100%; margin: 0; }
.pv svg.pv-lanes { width: 100%; height: 44px; display: block; cursor: pointer; }
.pv .pv-legend { color: #888; font-size: 12px; max-width: 120ch; margin: 0; }
`;

function el(tag, attrs = {}, ...children) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (k === "class") node.className = v; else if (k === "text") node.textContent = v; else node.setAttribute(k, v);
  }
  node.append(...children);
  return node;
}

function loadImages(resources) {
  const images = new Map();
  return Promise.all([...resources].map(([key, r]) => new Promise((done) => {
    const image = new Image();
    image.onload = () => { images.set(key, image); done(); };
    image.onerror = done;
    image.src = `data:${r.mimeType};base64,${r.data}`;
  }))).then(() => images);
}

function lastAtOrBefore(sorted, t) {
  let lo = 0, hi = sorted.length - 1;
  if (hi < 0 || sorted[0] > t) return null;
  while (lo < hi) { const mid = (lo + hi + 1) >> 1; if (sorted[mid] <= t) lo = mid; else hi = mid - 1; }
  return sorted[lo];
}

// Maps an app time in run `from` to run `to` by the scenario tap it follows.
function mapByTaps(t, from, to) {
  const count = Math.min(from.length, to.length);
  if (!count) return t - (from[0] ?? 0) + (to[0] ?? 0);
  let i = 0;
  while (i + 1 < count && from[i + 1] <= t) i += 1;
  const mapped = to[i] + (t - from[i]);
  return i + 1 < count ? Math.min(mapped, to[i + 1]) : mapped;
}

export async function mountPairView(root, entry, sides = ["before", "after"]) {
  if (!document.getElementById("pv-style")) document.head.append(el("style", { id: "pv-style" }, STYLE));
  root.replaceChildren();
  const single = sides.length === 1;
  const runs = Object.fromEntries(sides.map((s) => [s, entry[s]]));
  const title = (s) => (single ? "" : `${s === "before" ? "Before" : "After"} · `);
  const texts = await Promise.all(sides.map(async (s) => (await fetch(runs[s].logs)).text()));
  const timelines = {}, images = {};
  for (const [i, s] of sides.entries()) {
    timelines[s] = ReplayPlayer.buildTimeline(ReplayPlayer.parseOtlpLogs(texts[i]), runs[s].sessionId);
    images[s] = await loadImages(timelines[s].resources);
  }
  const recordTimes = Object.fromEntries(sides.map((s) => [s, timelines[s].frames.map((f) => f.timeMs)]));
  const V1 = await import("./v1/index.js"), { renderAt } = await import("./v1/render.js");
  const v1 = {}, v1Images = {};
  for (const [i, s] of sides.entries()) {
    v1[s] = V1.buildTimeline(V1.toReplayRecords(V1.parseOtlpJson(texts[i])), runs[s].sessionId);
    v1Images[s] = await loadImages(v1[s].resources);
  }
  const models = V1.MOTION_MODELS ? [V1.MOTION_MODELS.scroll, V1.MOTION_MODELS.transition] : null;
  const ANIMATORS = { step: null, v1: undefined, v1m: models && [...models, V1.declaredAnimator] };

  const viewer = el("select", { title: "How the replay fills the time between records" });
  for (const [v, label] of [["step", "V0 step"], ["v1", "V1 tween"], ...(models ? [["v1m", "V1 + motion models"]] : [])]) viewer.append(new Option(label, v, v === "v1", v === "v1"));
  const play = el("button", { text: "Play" }), speed = el("select");
  for (const v of ["0.25", "0.5", "1", "2", "4"]) speed.append(new Option(v, v, v === "1", v === "1"));
  const prevGap = el("button", { text: "◀ gap", title: "Seek to the previous walk gap over 1 s" });
  const nextGap = el("button", { text: "gap ▶", title: "Seek to the next walk gap over 1 s" });
  const clock = el("span", { class: "pv-status" });
  const scrub = el("input", { type: "range", min: "0", max: "0", step: "0.01", value: "0" });
  const lanes = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  lanes.setAttribute("class", "pv-lanes"); lanes.setAttribute("role", "img");
  lanes.setAttribute("aria-label", single ? "Walks and walk gaps over 1 s" : "Walk gaps over 1 s per run, before above and after below");
  if (single) lanes.style.height = "22px";
  const cells = {};
  const pairs = sides.map((s) => {
    const r = runs[s], video = el("video", { muted: "", playsinline: "", preload: "auto" });
    video.muted = true;
    const canvas = el("canvas"), status = el("span", { class: "pv-status" });
    cells[s] = { video, canvas, status };
    const sdk = (r.longestSdkGapMs / 1000).toFixed(2), wall = (r.longestWalkGapMs / 1000).toFixed(2);
    return el("div", { class: `pv-pair ${s}` },
      el("figure", {}, video, el("figcaption", {}, el("b", { text: `${title(s)}Revyl recording` }),
        el("br"), `run ${r.id} · Revyl session ${r.revylSessionId.slice(0, 8)}`)),
      el("figure", {}, el("div", { class: "pv-stage" }, canvas),
        el("figcaption", {}, el("b", { text: `${title(s)}Replay` }), el("br"), single ? `SDK: ${r.label.replace(/^(before|after): /, "")}` : r.label, el("br"),
          `${r.holes.length} SDK walk gap${r.holes.length === 1 ? "" : "s"} over 1 s · longest ${sdk} s`, el("br"),
          `longest with the app's main thread blocking: ${wall} s`), status));
  });
  root.append(el("div", { class: "pv" },
    el("div", { class: "pv-row" }, play, el("label", { text: "Speed" }), speed, el("label", { text: "Replay" }), viewer, prevGap, nextGap, clock),
    el("div", { class: "pv-track" }, scrub, lanes),
    el("p", { class: "pv-legend", text: (single
      ? "One scripted session: its Revyl recording beside the replay built from the same run's logs, on the recording's clock. Under the replay"
      : "Two runs of the same scripted session, before and after the capture-hole fix, each beside its own Revyl recording. The before recording drives the clock; the after run follows it tap by tap. Under each replay") + ": the time since the SDK last walked the screen, and since its newest replay record. A walk gap over 1 s that the SDK chose (not the app blocking its own main thread), when it did not look at the screen at all, is marked in vermilion here and on the lane" + (single ? " above (grey ticks are walks)" : "s above (before on top, after below; grey ticks are walks)") + ". A screen that doesn't change between walks sends no record, so record age alone isn't a hole. Replay picks how the replay fills the time between records: V0 step holds each record until the next, V1 tween (the viewer's default) blends them, and V1 + motion models also re-times each blend from the recorded touches: drags scroll with the finger and decelerate, taps start UIKit's transition spring." }),
    el("div", { class: "pv-grid" }, ...pairs)));

  const [lead, follow] = sides;
  const B = runs[lead], A = follow ? runs[follow] : null, vb = cells[lead].video, va = follow ? cells[follow].video : null;
  const videos = follow ? [vb, va] : [vb];
  vb.src = B.video; if (va) va.src = A.video;
  await Promise.all(videos.map((v) => new Promise((done) => { if (v.readyState >= 1) done(); else v.onloadedmetadata = done; })));
  const startMs = timelines[lead].frames[0].timeMs;
  const endMs = Math.min(B.endEpochMs, B.videoStartEpochMs + vb.duration * 1000);
  scrub.min = Math.max(0, (startMs - B.videoStartEpochMs) / 1000);
  scrub.max = (endMs - B.videoStartEpochMs) / 1000;

  const anchors = { lead: [startMs, ...B.taps], follow: A ? [timelines[follow].frames[0].timeMs, ...A.taps] : [] };
  const toAfter = (t) => mapByTaps(t, anchors.lead, anchors.follow);
  const toBefore = (t) => mapByTaps(t, anchors.follow, anchors.lead);
  const gapsOnClock = [...B.holes.map((h) => ({ run: lead, startMs: h.startMs, endMs: h.endMs })),
    ...(A ? A.holes.map((h) => ({ run: follow, startMs: toBefore(h.startMs), endMs: toBefore(h.endMs) })) : [])].sort((x, y) => x.startMs - y.startMs);

  let lanesWidth = 0, cursor = null;
  function drawLanes(nowMs) {
    const w = lanes.clientWidth || 800, span = endMs - startMs, x = (t) => ((t - startMs) / span) * w, h = single ? 22 : 44;
    if (w === lanesWidth && cursor) { cursor.setAttribute("x1", x(nowMs)); cursor.setAttribute("x2", x(nowMs)); return; }
    lanesWidth = w;
    const parts = single ? [`<rect x="0" y="2" width="${w}" height="16" fill="#0072B222"/>`, `<text x="4" y="14" font-size="10" fill="#888">walks</text>`]
      : [`<rect x="0" y="2" width="${w}" height="16" fill="#E69F0022"/><rect x="0" y="24" width="${w}" height="16" fill="#0072B222"/>`,
        `<text x="4" y="14" font-size="10" fill="#888">${lead}</text><text x="4" y="36" font-size="10" fill="#888">${follow}</text>`];
    for (const t of B.walks) if (t >= startMs && t <= endMs) parts.push(`<line x1="${x(t)}" x2="${x(t)}" y1="12" y2="18" stroke="#8888"/>`);
    if (A) for (const t of A.walks) { const m = toBefore(t); if (m >= startMs && m <= endMs) parts.push(`<line x1="${x(m)}" x2="${x(m)}" y1="34" y2="40" stroke="#8888"/>`); }
    for (const g of gapsOnClock) {
      const y = g.run === lead ? 2 : 24;
      parts.push(`<rect x="${x(g.startMs)}" y="${y}" width="${Math.max(2, x(g.endMs) - x(g.startMs))}" height="16" fill="${VERMILION}"><title>${g.run}: no walk for ${((g.endMs - g.startMs) / 1000).toFixed(1)} s</title></rect>`);
    }
    parts.push(`<line class="pv-cursor" x1="${x(nowMs)}" x2="${x(nowMs)}" y1="0" y2="${h}" stroke="${BLUE}" stroke-width="2"/>`);
    lanes.setAttribute("viewBox", `0 0 ${w} ${h}`);
    lanes.innerHTML = parts.join("");
    cursor = lanes.querySelector(".pv-cursor");
  }

  function drawSide(s, timeMs) {
    const { video, canvas, status } = cells[s], timeline = timelines[s];
    const frame = ReplayPlayer.frameAt(timeline, timeMs) || timeline.frames[0];
    const height = Math.max(260, Math.min(window.innerHeight - 400, 720, (window.innerWidth - 120) / (2 * sides.length) * 2.17));
    const scale = height / frame.viewport.height;
    const width = Math.round(frame.viewport.width * scale * devicePixelRatio), pixels = Math.round(height * devicePixelRatio);
    if (canvas.width !== width || canvas.height !== pixels) {
      canvas.width = width; canvas.height = pixels;
      canvas.style.width = `${Math.round(frame.viewport.width * scale)}px`; canvas.style.height = `${Math.round(height)}px`;
      video.style.height = `${Math.round(height)}px`;
    }
    if (viewer.value === "step") ReplayPlayer.render(canvas.getContext("2d"), frame, { scale: scale * devicePixelRatio, images: images[s], touches: ReplayPlayer.touchesNear(timeline, timeMs, 400) });
    else renderAt(canvas.getContext("2d"), v1[s], timeMs, { scale: scale * devicePixelRatio, images: v1Images[s], animators: ANIMATORS[viewer.value] });
    const walk = lastAtOrBefore(runs[s].walks, timeMs), record = lastAtOrBefore(recordTimes[s], timeMs);
    const walkAge = walk == null ? null : timeMs - walk, recordAge = record == null ? null : timeMs - record;
    const hole = runs[s].holes.find((h) => h.startMs <= timeMs && timeMs < h.endMs);
    status.textContent = (walkAge == null ? "no walk yet" : `last walk ${(walkAge / 1000).toFixed(2)} s ago`) +
      (recordAge == null ? "" : ` · last record ${(recordAge / 1000).toFixed(2)} s ago`) +
      (hole ? ` · inside a ${(hole.sdkMs / 1000).toFixed(1)} s walk gap: the SDK is not looking` : "");
    status.classList.toggle("hole", Boolean(hole) || (walkAge != null && walkAge > HOLE_MS));
  }

  let looping = false;
  function syncAfter(beforeMs, playing) {
    if (!va) return;
    const target = (toAfter(beforeMs) - A.videoStartEpochMs) / 1000, rate = Number(speed.value);
    if (!playing) { if (Math.abs(va.currentTime - target) > 0.02) va.currentTime = Math.max(0, target); return; }
    const error = va.currentTime - target;
    if (Math.abs(error) > SYNC_SEEK_S) { va.currentTime = Math.max(0, target); va.playbackRate = rate; }
    else va.playbackRate = rate * Math.min(1.1, Math.max(0.9, 1 - error));
  }
  function drawBefore(mediaS = vb.currentTime) {
    const timeMs = B.videoStartEpochMs + mediaS * 1000;
    drawSide(lead, timeMs);
    syncAfter(timeMs, !vb.paused);
    drawLanes(timeMs);
    scrub.value = mediaS;
    clock.textContent = `${Math.max(0, (timeMs - startMs) / 1000).toFixed(1)} s`;
  }
  function drawAfter(mediaS = va?.currentTime) { if (va) drawSide(follow, A.videoStartEpochMs + mediaS * 1000); }
  function seekMs(timeMs) { vb.currentTime = Math.max(Number(scrub.min), (timeMs - B.videoStartEpochMs) / 1000); drawBefore(); drawAfter(); }

  if (FRAME_CALLBACKS) {
    const onB = (now, f) => { drawBefore(f.mediaTime); vb.requestVideoFrameCallback(onB); };
    const onA = (now, f) => { drawAfter(f.mediaTime); va.requestVideoFrameCallback(onA); };
    vb.requestVideoFrameCallback(onB); va?.requestVideoFrameCallback(onA);
  } else {
    vb.onseeked = () => drawBefore(); if (va) va.onseeked = () => drawAfter();
  }
  const tick = () => { drawBefore(); drawAfter(); if (vb.paused) looping = false; else requestAnimationFrame(tick); };
  play.onclick = () => {
    if (vb.paused) { for (const v of videos) v.playbackRate = Number(speed.value); for (const v of videos) v.play(); }
    else for (const v of videos) v.pause();
  };
  vb.onplay = () => { play.textContent = "Pause"; if (!FRAME_CALLBACKS && !looping) { looping = true; requestAnimationFrame(tick); } };
  vb.onpause = () => { play.textContent = "Play"; va?.pause(); drawBefore(); drawAfter(); };
  vb.onended = () => va?.pause();
  viewer.onchange = () => { drawBefore(); drawAfter(); };
  speed.onchange = () => { for (const v of videos) v.playbackRate = Number(speed.value); };
  scrub.oninput = () => { vb.currentTime = Number(scrub.value); drawBefore(); };
  const nowMs = () => B.videoStartEpochMs + vb.currentTime * 1000;
  nextGap.onclick = () => { const g = gapsOnClock.find((x) => x.startMs > nowMs() + 600); if (g) { vb.pause(); seekMs(g.startMs - 500); } };
  prevGap.onclick = () => { const g = gapsOnClock.findLast((x) => x.startMs < nowMs() - 600); if (g) { vb.pause(); seekMs(g.startMs - 500); } };
  lanes.onclick = (e) => { const r = lanes.getBoundingClientRect(); vb.pause(); seekMs(startMs + ((e.clientX - r.left) / r.width) * (endMs - startMs)); };
  window.addEventListener("resize", () => { lanesWidth = 0; drawBefore(); drawAfter(); });
  seekMs(startMs);
  return { pause: () => { for (const v of videos) v.pause(); } };
}
