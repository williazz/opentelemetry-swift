// Recording-beside-replay view for the capture-hole study: one run's Revyl recording beside its replay, or
// two runs (before and after) on one clock, with each run's walk gaps marked. The lead run plays in <otel-session-replay>
// with its recording in the element's beside slot, so the element's control bar drives both. Needs replay-player.js
// loaded as ReplayPlayer for the step viewer, and in v1/ the V1 core build, for the V1 tween and for its motion models
// when the build has them, and the element's embed build, otel-session-replay.js.
// An entry is {app, title?, before, after}, shown as sides: one run, with a Build menu that swaps both players to the
// other run at the same scenario moment, or both runs side by side. Each run is {id, label, sessionId, logs, video,
// videoStartEpochMs, endEpochMs, taps, walks, holes: [{startMs, endMs, sdkMs}], longestWalkGapMs, openAtMs?} from
// demo/build_holes.py; openAtMs is where the view opens.
const HOLE_MS = 1000, SYNC_SEEK_S = 0.25, FRAME_CALLBACKS = "requestVideoFrameCallback" in HTMLVideoElement.prototype;
const VERMILION = "#D55E00", BLUE = "#0072B2";

const STYLE = `
[hidden] { display: none !important; }
.pv { display: flex; flex-direction: column; gap: 10px; }
.pv-row { display: flex; gap: 12px; align-items: center; flex-wrap: wrap; }
.pv-grid { display: flex; gap: 24px; align-items: flex-start; }
.pv-pair { display: flex; gap: 8px; align-items: flex-start; padding: 8px; border-radius: 14px; }
.pv-lead { display: flex; flex-direction: column; gap: 4px; }
.pv-lead .pv-captions { display: flex; gap: 16px; }
.pv-lead .pv-captions figcaption { flex: 1; }
.pv-labels { display: flex; justify-content: center; align-items: flex-end; gap: 16px; }
.pv-labels div { display: flex; flex-direction: column; align-items: center; text-align: center; white-space: nowrap; }
.pv-labels b { font-size: clamp(11px, 3vw, 14px); line-height: 1.2; }
.pv-labels span { color: #888; font-size: 12px; font-variant-numeric: tabular-nums; }
.pv select { max-width: 100%; }
.pv otel-session-replay { --otel-replay-device-radius: 20px; }
.pv-pair.before { background: #E69F0014; } .pv-pair.after { background: #0072B214; }
.pv figure { margin: 0; display: flex; flex-direction: column; gap: 4px; }
.pv figcaption { color: #888; font-size: 12px; max-width: 34ch; }
.pv figcaption b { color: CanvasText; }
.pv-pair > figure video, .pv .pv-stage { border: 1px solid #8884; border-radius: 20px; overflow: hidden; background: #fff; display: block; }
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

export async function mountPairView(root, entry, sides = ["before", "after"], options = {}) {
  if (!document.getElementById("pv-style")) document.head.append(el("style", { id: "pv-style" }, STYLE));
  root.pvTeardown?.();
  root.replaceChildren();
  const teardown = new AbortController();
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
  await import("./v1/otel-session-replay.js");
  const v1 = {}, v1Images = {};
  for (const [i, s] of sides.entries()) {
    v1[s] = V1.buildTimeline(V1.toReplayRecords(V1.parseOtlpJson(texts[i])), runs[s].sessionId);
    v1Images[s] = await loadImages(v1[s].resources);
  }
  const models = V1.MOTION_MODELS ? [V1.MOTION_MODELS.scroll, V1.MOTION_MODELS.transition] : null;
  const ANIMATORS = { step: null, v1: undefined, v1m: models && [...models, V1.declaredAnimator] };

  const viewer = el("select", { class: "pv-viewer", title: "How the replay fills the time between records" });
  const chosenViewer = options.viewer ?? "v1";
  for (const [v, label] of [["step", "V0 step"], ["v1", "V1 tween"], ...(models ? [["v1m", "V1 + motion models"]] : [])]) viewer.append(new Option(label, v, v === chosenViewer, v === chosenViewer));
  const build = el("select", { class: "pv-build", title: "Which SDK build's run both players show" });
  const switchable = single && entry.before && entry.after;
  if (switchable) for (const s of ["before", "after"]) build.append(new Option(`${s === "before" ? "before fix" : "after fix"}: ${entry[s].label.replace(/^(before|after): /, "")}`, s, s === sides[0], s === sides[0]));
  const prevGap = el("button", { text: "◀ gap", title: "Seek to the previous walk gap over 1 s" });
  const nextGap = el("button", { text: "gap ▶", title: "Seek to the next walk gap over 1 s" });
  const lanes = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  lanes.setAttribute("class", "pv-lanes"); lanes.setAttribute("role", "img");
  lanes.setAttribute("aria-label", single ? "Walks and walk gaps over 1 s" : "Walk gaps over 1 s per run, before above and after below");
  if (single) lanes.style.height = "22px";
  const cells = {};
  const player = el("otel-session-replay", { "aria-label": "Revyl recording beside its replay" });
  const labels = el("div", { class: "pv-labels" });
  const pairs = sides.map((s, index) => {
    const r = runs[s], video = el("video", { muted: "", playsinline: "", preload: "auto" });
    video.muted = true;
    const canvas = el("canvas"), status = el("span", { class: "pv-status" });
    cells[s] = { video, canvas, status };
    const sdk = (r.longestSdkGapMs / 1000).toFixed(2), wall = (r.longestWalkGapMs / 1000).toFixed(2);
    const recordingCaption = el("figcaption", {}, el("b", { text: `${title(s)}Revyl recording` }),
      el("br"), `run ${r.id} · Revyl session ${r.revylSessionId.slice(0, 8)}`);
    const replayCaption = el("figcaption", {}, el("b", { text: `${title(s)}Replay` }), el("br"), single ? `SDK: ${r.label.replace(/^(before|after): /, "")}` : r.label, el("br"),
      `${r.holes.length} SDK walk gap${r.holes.length === 1 ? "" : "s"} over 1 s · longest ${sdk} s`, el("br"),
      `longest with the app's main thread blocking: ${wall} s`);
    if (index === 0) {
      video.slot = "beside";
      player.append(video);
      recordingCaption.replaceChildren(`Revyl session ${r.revylSessionId.slice(0, 8)}`);
      replayCaption.replaceChildren(...[...replayCaption.childNodes].slice(2));
      const run = `${r.id} · ${s} fix`;
      labels.append(el("div", {}, el("b", { text: "Recording (Revyl video)" }), el("span", { text: run })),
        el("div", {}, el("b", { text: "Replay (OTel logs)" }), el("span", { text: run })));
      return el("div", { class: `pv-pair pv-lead ${s}` }, labels, player, el("div", { class: "pv-captions" }, recordingCaption, replayCaption), status);
    }
    return el("div", { class: `pv-pair ${s}` },
      el("figure", {}, video, recordingCaption),
      el("figure", {}, el("div", { class: "pv-stage" }, canvas), replayCaption, status));
  });
  root.append(el("div", { class: "pv" },
    el("div", { class: "pv-row" }, ...(switchable ? [el("label", { text: "Build" }), build] : []), el("label", { text: "Replay" }), viewer, prevGap, nextGap),
    el("div", { class: "pv-track" }, lanes),
    el("div", { class: "pv-grid" }, ...pairs),
    el("p", { class: "pv-legend", text: (single
      ? "One scripted session: its Revyl recording beside the replay built from the same run's logs, on the recording's clock. Under the replay"
      : "Two runs of the same scripted session, before and after the capture-hole fix, each beside its own Revyl recording. The before recording drives the clock; the after run follows it tap by tap. Under each replay") + ": the time since the SDK last walked the screen, and since its newest replay record. A walk gap over 1 s that the SDK chose (not the app blocking its own main thread), when it did not look at the screen at all, is marked in vermilion here and on the lane" + (single ? " above (grey ticks are walks)" : "s above (before on top, after below; grey ticks are walks)") + ". A screen that doesn't change between walks sends no record, so record age alone isn't a hole. Replay picks how the replay fills the time between records: V0 step holds each record until the next, V1 tween (the viewer's default) blends them, and V1 + motion models also re-times each blend from the recorded touches: drags scroll with the finger and decelerate, taps start UIKit's transition spring." })));

  const [lead, follow] = sides;
  const B = runs[lead], A = follow ? runs[follow] : null, vb = cells[lead].video, va = follow ? cells[follow].video : null;
  const videos = follow ? [vb, va] : [vb];
  vb.src = B.video; if (va) va.src = A.video;
  await Promise.all(videos.map((v) => new Promise((done) => { if (v.readyState >= 1) done(); else v.onloadedmetadata = done; })));
  const startMs = timelines[lead].frames[0].timeMs;
  const endMs = Math.min(B.endEpochMs, B.videoStartEpochMs + vb.duration * 1000);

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

  const viewHeight = () => Math.max(260, Math.min(window.innerHeight - 400, 720, (window.innerWidth - 120) / (2 * sides.length) * 2.17));
  function drawReplay(s, ctx, timeMs, scale, touches) {
    const timeline = timelines[s];
    if (viewer.value === "step") {
      const frame = ReplayPlayer.frameAt(timeline, timeMs) || timeline.frames[0];
      ReplayPlayer.render(ctx, frame, { scale, images: images[s], touches: touches ? ReplayPlayer.touchesNear(timeline, timeMs, 400) : [] });
    } else renderAt(ctx, v1[s], timeMs, { scale, images: v1Images[s], animators: ANIMATORS[viewer.value], touches });
  }
  const renderLead = (ctx, _timeline, timeMs, options) => drawReplay(lead, ctx, timeMs, options.scale, options.touches !== false);
  function sizePlayer() {
    const { width, height } = timelines[lead].frames[0].viewport, inset = 24, gap = 16;
    const room = single ? root.clientWidth - 16 : Infinity;
    let view = viewHeight();
    const natural = (2 * width * view) / height + gap + inset;
    if (natural > room) view = ((room - gap - inset) * height) / (2 * width);
    const playerWidth = Math.floor(Math.min(room, Math.max(480, natural)));
    const device = Math.floor(width * Math.min((playerWidth - inset - gap) / 2 / width, view / height));
    player.style.height = `${Math.round(view + inset)}px`;
    player.style.width = `${playerWidth}px`;
    labels.style.width = `${playerWidth}px`;
    for (const label of labels.children) label.style.width = `${device}px`;
  }

  function drawStatus(s, timeMs) {
    const { status } = cells[s];
    const walk = lastAtOrBefore(runs[s].walks, timeMs), record = lastAtOrBefore(recordTimes[s], timeMs);
    const walkAge = walk == null ? null : timeMs - walk, recordAge = record == null ? null : timeMs - record;
    const hole = runs[s].holes.find((h) => h.startMs <= timeMs && timeMs < h.endMs);
    const traced = runs[s].walks.length > 0;
    status.textContent = (!traced ? "" : walkAge == null ? "no walk yet · " : `last walk ${(walkAge / 1000).toFixed(2)} s ago · `) +
      (recordAge == null ? "no record yet" : `last record ${(recordAge / 1000).toFixed(2)} s ago`) +
      (hole ? ` · inside a ${(hole.sdkMs / 1000).toFixed(1)} s walk gap: the SDK is not looking` : "");
    status.classList.toggle("hole", Boolean(hole) || (walkAge != null && walkAge > HOLE_MS));
  }

  function drawFollow(timeMs) {
    const { video, canvas } = cells[follow], frame = timelines[follow].frames[0];
    const height = viewHeight(), scale = height / frame.viewport.height;
    const width = Math.round(frame.viewport.width * scale * devicePixelRatio), pixels = Math.round(height * devicePixelRatio);
    if (canvas.width !== width || canvas.height !== pixels) {
      canvas.width = width; canvas.height = pixels;
      canvas.style.width = `${Math.round(frame.viewport.width * scale)}px`; canvas.style.height = `${Math.round(height)}px`;
      video.style.height = `${Math.round(height)}px`;
    }
    drawReplay(follow, canvas.getContext("2d"), timeMs, scale * devicePixelRatio, true);
    drawStatus(follow, timeMs);
  }

  let looping = false;
  function syncAfter(beforeMs, playing) {
    if (!va) return;
    const target = (toAfter(beforeMs) - A.videoStartEpochMs) / 1000, rate = vb.playbackRate;
    if (!playing) { if (Math.abs(va.currentTime - target) > 0.02) va.currentTime = Math.max(0, target); return; }
    const error = va.currentTime - target;
    if (Math.abs(error) > SYNC_SEEK_S) { va.currentTime = Math.max(0, target); va.playbackRate = rate; }
    else va.playbackRate = rate * Math.min(1.1, Math.max(0.9, 1 - error));
  }
  function drawBefore(mediaS = vb.currentTime) {
    const timeMs = B.videoStartEpochMs + mediaS * 1000;
    drawStatus(lead, timeMs);
    syncAfter(timeMs, !vb.paused);
    drawLanes(timeMs);
  }
  function drawAfter(mediaS = va?.currentTime) { if (va) drawFollow(A.videoStartEpochMs + mediaS * 1000); }
  function seekMs(timeMs) { player.seek((timeMs - player.timeline.startMs) / 1000); drawBefore(); drawAfter(); }

  sizePlayer();
  player.sessionId = B.sessionId;
  const leadRenderer = () => (viewer.value === "v1" && v1[lead].webViews?.size ? null : renderLead);
  player.renderer = leadRenderer();
  const loaded = new Promise((done) => player.addEventListener("loadedmetadata", done, { once: true }));
  player.source = V1.toReplayRecords(V1.parseOtlpJson(texts[0]));
  await loaded;
  player.syncTo(vb, { startEpochMs: B.videoStartEpochMs });

  if (FRAME_CALLBACKS) {
    const onB = (now, f) => { drawBefore(f.mediaTime); vb.requestVideoFrameCallback(onB); };
    const onA = (now, f) => { drawAfter(f.mediaTime); va.requestVideoFrameCallback(onA); };
    vb.requestVideoFrameCallback(onB); va?.requestVideoFrameCallback(onA);
  } else {
    vb.onseeked = () => drawBefore(); if (va) va.onseeked = () => drawAfter();
  }
  const tick = () => { drawBefore(); drawAfter(); if (vb.paused) looping = false; else requestAnimationFrame(tick); };
  vb.onplay = () => {
    if (va) { va.playbackRate = vb.playbackRate; va.play(); }
    if (!FRAME_CALLBACKS && !looping) { looping = true; requestAnimationFrame(tick); }
  };
  vb.onpause = () => { va?.pause(); drawBefore(); drawAfter(); };
  vb.onended = () => va?.pause();
  vb.onratechange = () => { if (va) va.playbackRate = vb.playbackRate; };
  viewer.onchange = () => { player.renderer = leadRenderer(); drawBefore(); drawAfter(); };
  const nowMs = () => B.videoStartEpochMs + vb.currentTime * 1000;
  nextGap.onclick = () => { const g = gapsOnClock.find((x) => x.startMs > nowMs() + 600); if (g) { vb.pause(); seekMs(g.startMs - 500); } };
  prevGap.onclick = () => { const g = gapsOnClock.findLast((x) => x.startMs < nowMs() - 600); if (g) { vb.pause(); seekMs(g.startMs - 500); } };
  lanes.onclick = (e) => { const r = lanes.getBoundingClientRect(); vb.pause(); seekMs(startMs + ((e.clientX - r.left) / r.width) * (endMs - startMs)); };
  window.addEventListener("resize", () => { lanesWidth = 0; sizePlayer(); drawBefore(); drawAfter(); }, { signal: teardown.signal });
  root.pvTeardown = () => { teardown.abort(); for (const v of videos) { v.pause(); v.removeAttribute("src"); v.load(); } };
  const openAt = options.startMs ?? B.openAtMs ?? startMs;
  seekMs(Math.min(endMs, Math.max(startMs, openAt)));
  if (options.playing) vb.play();
  const view = { pause: () => { for (const v of videos) v.pause(); }, player, side: lead };
  build.onchange = async () => {
    const other = build.value, playing = !vb.paused, at = mapByTaps(nowMs(), B.taps, entry[other].taps);
    const next = await mountPairView(root, entry, [other], { startMs: at, viewer: viewer.value, playing, onBuild: options.onBuild });
    Object.assign(view, next);
    options.onBuild?.(other);
  };
  return view;
}
