import { record } from "@rrweb/record";
import { privateEvents } from "./private-events.js";
import { privateFrames } from "./private-frames.js";

const config = __OTEL_SESSION_REPLAY_WEB_CONFIG__;
const SENSITIVE_AUTOCOMPLETE = /\b(one-time-code|current-password|new-password|cc-number|cc-csc|cc-exp)\b/;
const IMAGES = "img,picture,video,canvas,svg image,embed,object";
const SAFE_AREA_SETTLE_MS = [250, 1000, 3000];
const ANIMATION_BATCH_MS = 100;
const ANIMATION_ID_ATTEMPTS = 3;
const KEYFRAME_DEFAULTS = { offset: null, easing: "linear", composite: "auto" };
const TIMING_DEFAULTS = { delay: 0, endDelay: 0, iterations: 1, iterationStart: 0, direction: "normal", easing: "linear", fill: "auto" };
const WEB_SCHEMES = /^(https?|data|blob|about|javascript|wss?):$/;
const ASSET_LIMITS = { perPage: 300, bytes: 8_000_000, scanMs: 500 };
const ASSET_SELECTOR = "img[src],img[srcset],source[srcset],image[href],link[rel~=icon][href],[style*='url(']";
const PRIVATE_ASSET_ORIGIN = "otel-asset://replay/";
const PRIVATE_ASSET_TYPES = {
  image: new Set(["image/png", "image/apng", "image/jpeg", "image/gif", "image/webp", "image/svg+xml", "image/avif", "image/x-icon", "image/vnd.microsoft.icon", "image/bmp"]),
  font: new Set(["font/woff", "font/woff2", "font/ttf", "font/otf"]),
};
const MASKED_INPUTS = Object.fromEntries(
  "color date datetime-local email month number range search tel text time url week textarea select password hidden"
    .split(" ")
    .map((type) => [type, true]),
);
const SVG_NAMESPACE = "http://www.w3.org/2000/svg";
const SHA256_K = new Uint32Array([
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01,
  0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
  0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08,
  0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]);

function sha256Hex(bytes) {
  const length = bytes.length;
  const padded = new Uint8Array(((length + 9 + 63) >> 6) << 6);
  padded.set(bytes);
  padded[length] = 0x80;
  const view = new DataView(padded.buffer);
  view.setUint32(padded.length - 8, Math.floor(length / 0x20000000));
  view.setUint32(padded.length - 4, (length << 3) >>> 0);
  const h = new Uint32Array([0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]);
  const w = new Uint32Array(64);
  const rotr = (x, n) => (x >>> n) | (x << (32 - n));
  for (let block = 0; block < padded.length; block += 64) {
    for (let i = 0; i < 16; i++) w[i] = view.getUint32(block + i * 4);
    for (let i = 16; i < 64; i++) {
      const s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      const s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    let [a, b, c, d, e, f, g, k] = h;
    for (let i = 0; i < 64; i++) {
      const t1 = k + (rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)) + ((e & f) ^ (~e & g)) + SHA256_K[i] + w[i];
      const t2 = (rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
      k = g; g = f; f = e; e = (d + t1) >>> 0; d = c; c = b; b = a; a = (t1 + t2) >>> 0;
    }
    h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e; h[5] += f; h[6] += g; h[7] += k;
  }
  return Array.from(h, (x) => x.toString(16).padStart(8, "0")).join("");
}

async function sha256(buffer) {
  if (window.crypto && crypto.subtle && window.isSecureContext) {
    try {
      const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", buffer));
      return Array.from(digest, (x) => x.toString(16).padStart(2, "0")).join("");
    } catch (error) {}
  }
  return sha256Hex(new Uint8Array(buffer));
}

function install() {
  const existing = window.__otelSessionReplayWeb;
  if (existing && existing.generation === config.generation) {
    existing.checkout();
    return;
  }
  existing?.retire?.();
  const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers[config.handler];
  const emitsHere = window.parent === window;
  const crossOriginFrames = config.crossOriginFrames !== false &&
    (!config.maskText || (window.isSecureContext && !!crypto.subtle && !!config.generation));
  if ((emitsHere && !handler) || (!crossOriginFrames && !emitsHere)) return;
  let retired = false;

  let buffer = [];
  let flushTimer = null;
  let tokens = config.bytesPerMinute;
  let refilledAt = Date.now();
  let dropped = null;
  const assetOrigin = config.maskText ? PRIVATE_ASSET_ORIGIN : location.host ? `${location.protocol}//${location.host}/` : "";
  let assetsHashed = [];
  let resumeTimer = null;
  let stopRecording = null;

  const isSensitive = (element) =>
    !!element && (element.type === "password" || SENSITIVE_AUTOCOMPLETE.test(element.getAttribute("autocomplete") || ""));
  const mask = (text) => text.replace(/\S/g, "*");

  const privateAssets = new Map();
  const pageNonce = config.maskText ? Array.from(crypto.getRandomValues(new Uint32Array(4)), (n) => n.toString(16).padStart(8, "0")).join("") : "";
  function privateAsset(value, kind) {
    if (!value || !PRIVATE_ASSET_TYPES[kind] || kind === "image" && config.blockImages) return "";
    let url;
    try { url = new URL(value, document.baseURI); } catch { return ""; }
    if (!url.host || url.host !== location.host || url.protocol !== location.protocol || url.username || url.password ||
        /^(?:file|blob|data|javascript|ws|wss):$/.test(url.protocol)) return "";
    const key = url.href;
    let entry = privateAssets.get(key);
    if (!entry) {
      if (privateAssets.size >= ASSET_LIMITS.perPage) return "";
      entry = { alias: pageNonce + privateAssets.size.toString(36), kind };
      privateAssets.set(key, entry);
    }
    if (!assetsSeen.has(key)) {
      assetsSeen.add(key);
      assetQueue.push(key);
      queueMicrotask(hashAssets);
    }
    return PRIVATE_ASSET_ORIGIN + entry.alias;
  }
  const sanitize = config.maskText ? privateEvents(record.mirror, privateAsset, emitsHere ? emit : null) : null;
  const frameRelay = config.maskText && crossOriginFrames
    ? privateFrames(config.generation, privateEvents(record.mirror, () => ""), () => !retired)
    : null;
  const utf8Bytes = (text) => {
    let bytes = text.length;
    for (let i = 0; i < text.length; i++) {
      const code = text.charCodeAt(i);
      if (code >= 0x80) bytes += code >= 0x800 && (code < 0xd800 || code > 0xdfff) ? 2 : 1;
    }
    return bytes;
  };

  function refill(now) {
    tokens = Math.min(config.bytesPerMinute, tokens + ((now - refilledAt) * config.bytesPerMinute) / 60000);
    refilledAt = now;
  }

  function scheduleResume() {
    if (resumeTimer !== null) return;
    resumeTimer = setTimeout(resume, Math.max(250, ((1 - tokens) * 60000) / config.bytesPerMinute));
  }

  function resume() {
    resumeTimer = null;
    if (!dropped || !stopRecording) return;
    const now = Date.now();
    refill(now);
    const notice = JSON.stringify([{ type: 5, timestamp: now, data: { tag: "otel.replay.dropped", payload: dropped } }]);
    const noticeBytes = utf8Bytes(notice);
    if (tokens <= noticeBytes) {
      scheduleResume();
      return;
    }
    dropped = null;
    tokens -= noticeBytes;
    handler.postMessage({ t: now, e: notice, g: config.generation });
    if (flushTimer !== null) clearTimeout(flushTimer);
    flushTimer = null;
    buffer = [];
    record.takeFullSnapshot(true);
  }

  function post(events) {
    const now = Date.now();
    refill(now);
    const json = JSON.stringify(events);
    const bytes = utf8Bytes(json) + (assetsHashed.length ? utf8Bytes(JSON.stringify(assetsHashed)) : 0);
    if (dropped || tokens <= 0) {
      dropped = dropped || { events: 0, bytes: 0, since: events.length ? events[0].timestamp : now };
      dropped.events += events.length;
      dropped.bytes += bytes;
      scheduleResume();
      return;
    }
    tokens -= bytes;
    const message = { t: events.length ? events[0].timestamp : now, e: json, g: config.generation };
    if (assetsHashed.length) {
      message.o = assetOrigin;
      message.a = assetsHashed;
      message.at = now;
      assetsHashed = [];
    }
    handler.postMessage(message);
  }

  function flush() {
    if (flushTimer !== null) {
      clearTimeout(flushTimer);
      flushTimer = null;
    }
    if (buffer.length === 0 && !assetsHashed.length) return;
    const events = buffer;
    buffer = [];
    post(events);
  }

  let safeArea = null;
  function emitSafeArea(always) {
    if (!stopRecording) return;
    const probe = document.createElement("div");
    probe.style.cssText =
      "position:fixed;visibility:hidden;pointer-events:none;padding:env(safe-area-inset-top) env(safe-area-inset-right) env(safe-area-inset-bottom) env(safe-area-inset-left)";
    document.documentElement.appendChild(probe);
    const style = getComputedStyle(probe);
    const insets = {
      top: parseFloat(style.paddingTop) || 0,
      right: parseFloat(style.paddingRight) || 0,
      bottom: parseFloat(style.paddingBottom) || 0,
      left: parseFloat(style.paddingLeft) || 0,
    };
    probe.remove();
    const key = JSON.stringify(insets);
    if (!always && key === safeArea) return;
    safeArea = key;
    record.addCustomEvent("otel.safe-area", insets);
  }

  const animationNumbers = new WeakMap();
  const animationsSent = new WeakSet();
  let animationCount = 0;
  let animationQueue = [];

  function animationNumber(animation) {
    let number = animationNumbers.get(animation);
    if (number === undefined) {
      number = ++animationCount;
      animationNumbers.set(animation, number);
      animation.addEventListener("cancel", () => {
        if (animationsSent.has(animation)) queueAnimation({ animation, cancelled: true });
      });
    }
    return number;
  }

  function queueAnimation(entry) {
    if (!stopRecording) return;
    animationQueue.push(entry);
    if (animationQueue.length > 1) return;
    requestAnimationFrame(sendAnimations);
    setTimeout(sendAnimations, ANIMATION_BATCH_MS);
  }

  function withoutDefaults(source, defaults) {
    const kept = {};
    for (const key in source) {
      const value = source[key];
      if (key === "computedOffset" || (key in defaults && defaults[key] === value)) continue;
      if (typeof value === "string" || typeof value === "number") kept[key] = value;
    }
    return kept;
  }

  function describeAnimation({ element, animation, attempt }, retries) {
    const effect = animation.effect;
    if (!effect || !effect.getKeyframes || effect.pseudoElement || animation.playState === "idle") return null;
    if (animation.playState === "finished" && effect.getComputedTiming().progress === null) return null;
    const id = record.mirror.getId(element);
    if (id < 0) {
      if (attempt < ANIMATION_ID_ATTEMPTS) retries.push({ element, animation, attempt: attempt + 1 });
      return null;
    }
    const timing = effect.getTiming();
    const described = {
      n: animationNumber(animation),
      id,
      kf: effect.getKeyframes().map((frame) => withoutDefaults(frame, KEYFRAME_DEFAULTS)),
      t: withoutDefaults({ ...timing, iterations: timing.iterations === Infinity ? -1 : timing.iterations }, TIMING_DEFAULTS),
    };
    const rate = animation.playState === "paused" ? 0 : animation.playbackRate;
    if (rate !== 1) described.r = rate;
    if (typeof animation.currentTime === "number" && animation.currentTime > 0) described.s = animation.currentTime;
    animationsSent.add(animation);
    return described;
  }

  function sendAnimations() {
    if (!animationQueue.length) return;
    const queued = animationQueue;
    animationQueue = [];
    if (!stopRecording) return;
    const sent = [];
    const retries = [];
    for (const entry of queued) {
      try {
        const described = entry.cancelled ? { n: animationNumber(entry.animation), c: 1 } : describeAnimation(entry, retries);
        if (described) sent.push(described);
      } catch (error) {}
    }
    if (sent.length) record.addCustomEvent("otel.animate", { a: sent });
    for (const entry of retries) queueAnimation(entry);
  }

  function recordRunningAnimations() {
    if (!stopRecording || typeof document.getAnimations !== "function") return;
    for (const animation of document.getAnimations()) {
      if (animation.constructor === Animation && animation.effect && animation.effect.target)
        queueAnimation({ element: animation.effect.target, animation, attempt: ANIMATION_ID_ATTEMPTS });
    }
  }

  const assetsSeen = new Set();
  let assetQueue = [];
  let assetScan = null;
  let assetFetching = false;

  function schemeUrl(value) {
    try {
      const url = new URL(value.trim(), document.baseURI);
      return WEB_SCHEMES.test(url.protocol) ? null : url.href;
    } catch (error) {
      return null;
    }
  }

  function queueAsset(value) {
    const url = value && schemeUrl(value);
    if (!url || assetsSeen.has(url) || assetsSeen.size >= ASSET_LIMITS.perPage) return;
    assetsSeen.add(url);
    assetQueue.push(url);
  }

  function queueCssUrls(text) {
    for (const match of text.matchAll(/url\(\s*(['"]?)([^'")]+)\1\s*\)/g)) queueAsset(match[2]);
  }

  function scanAssets() {
    assetScan = null;
    if (!stopRecording) return;
    for (const element of document.querySelectorAll(ASSET_SELECTOR)) {
      queueAsset(element.getAttribute("src"));
      queueAsset(element.getAttribute("href"));
      for (const candidate of (element.getAttribute("srcset") || "").split(",")) queueAsset(candidate.trim().split(/\s+/)[0]);
      const style = element.getAttribute("style");
      if (style) queueCssUrls(style);
    }
    for (const sheet of document.styleSheets) {
      let rules;
      try {
        rules = sheet.cssRules;
      } catch (error) {
        continue;
      }
      for (const rule of rules) if (rule.cssText.includes("url(")) queueCssUrls(rule.cssText);
    }
    hashAssets();
  }

  function scheduleAssetScan() {
    if (config.maskText || config.blockImages || assetScan !== null || !stopRecording) return;
    assetScan = setTimeout(scanAssets, ASSET_LIMITS.scanMs);
  }

  async function privateAssetBytes(response) {
    const reader = response.body?.getReader();
    if (!reader || Number(response.headers.get("content-length")) > ASSET_LIMITS.bytes) return null;
    const chunks = [];
    let length = 0;
    while (true) {
      const { value, done } = await reader.read();
      if (done) return new Blob(chunks).arrayBuffer();
      length += value.byteLength;
      if (length > ASSET_LIMITS.bytes) return null;
      chunks.push(value);
    }
  }

  async function hashAssets() {
    if (assetFetching) return;
    assetFetching = true;
    try {
      while (assetQueue.length && stopRecording) {
        const url = assetQueue.shift();
        const entry = privateAssets.get(url);
        const controller = entry ? new AbortController() : null;
        const timeout = controller && setTimeout(() => controller.abort(), 5000);
        try {
          const response = await fetch(url, entry ? { signal: controller.signal, redirect: "error", cache: "force-cache", credentials: "same-origin", referrerPolicy: "no-referrer" } : undefined);
          if (!response.ok) continue;
          const type = (response.headers.get("content-type") || "").split(";")[0].trim();
          if (entry && !PRIVATE_ASSET_TYPES[entry.kind].has(type)) continue;
          const buffer = entry ? await privateAssetBytes(response) : await response.arrayBuffer();
          if (!buffer || buffer.byteLength > ASSET_LIMITS.bytes) continue;
          const hash = await sha256(buffer);
          const sent = entry ? PRIVATE_ASSET_ORIGIN + entry.alias : url;
          if (stopRecording) assetsHashed.push([sent.startsWith(assetOrigin) ? sent.slice(assetOrigin.length) : sent, hash, type]);
        } catch (error) {} finally { if (controller) { clearTimeout(timeout); controller.abort(); } }
      }
    } finally {
      assetFetching = false;
      if (assetsHashed.length && stopRecording) flush();
    }
  }

  function hookAnimations() {
    const proto = window.Element && Element.prototype;
    const original = proto && proto.animate;
    if (typeof original !== "function") return;
    const animate = {
      animate(keyframes, options) {
        const animation = original.apply(this, arguments);
        if (!stopRecording) return animation;
        try {
          animationNumber(animation);
          queueAnimation({ element: this, animation, attempt: 0 });
        } catch (error) {}
        return animation;
      },
    }.animate;
    Object.defineProperty(animate, "length", { value: original.length });
    const descriptor = Object.getOwnPropertyDescriptor(proto, "animate");
    Object.defineProperty(proto, "animate", { ...descriptor, value: animate });
    return () => {
      if (proto.animate === animate) Object.defineProperty(proto, "animate", descriptor);
    };
  }

  let reportedSanitizerFailure = false;
  function emit(event) {
    if (retired) return;
    if (sanitize) {
      try {
        if (!sanitize(event)) return;
      } catch {
        if (!reportedSanitizerFailure) console.warn("otel session replay: discarded an unsupported masked web event");
        reportedSanitizerFailure = true;
        return;
      }
    }
    if (event.type === 2 || (event.type === 3 && event.data && event.data.source === 0)) scheduleAssetScan();
    if (event.type === 2) {
      setTimeout(() => emitSafeArea(true), 0);
      setTimeout(() => {
        try {
          recordRunningAnimations();
        } catch (error) {}
      }, 0);
      for (const ms of SAFE_AREA_SETTLE_MS) setTimeout(() => emitSafeArea(false), ms);
    }
    buffer.push(event);
    if (event.type === 2 || buffer.length >= config.maximumBatchEvents) flush();
    else if (flushTimer === null) flushTimer = setTimeout(flush, config.flushMs);
  }

  function start() {
    if (retired || stopRecording) return;
    stopRecording =
      record({
        emit: emitsHere ? emit : undefined,
        recordCrossOriginIframes: crossOriginFrames,
        frameRelay,
        recordAfter: "DOMContentLoaded",
        checkoutEveryNms: config.checkoutMs,
        inlineStylesheet: true,
        recordCanvas: false,
        collectFonts: false,
        inlineImages: false,
        sampling: { mousemove: false, mouseInteraction: false, scroll: 100, media: 800 },
        slimDOMOptions: {
          script: true,
          comment: true,
          headFavicon: true,
          headWhitespace: true,
          headMetaSocial: true,
          headMetaRobots: true,
          headMetaHttpEquiv: true,
          headMetaVerification: true,
          headMetaAuthorship: true,
          headMetaDescKeywords: !!config.maskText,
        },
        maskInputOptions: MASKED_INPUTS,
        maskInputFn: (text, element) => (isSensitive(element) ? "***" : config.maskInputs ? mask(text) : text),
        maskTextSelector: config.maskText ? "*" : null,
        blockSelector: config.blockImages ? IMAGES : null,
      }) || null;
    scheduleAssetScan();
  }

  const control = window.__otelSessionReplayWeb = {
    generation: config.generation,
    retire() {
      retired = true;
      this.stop();
      lifecycle.abort();
      unhookAnimations?.();
      if (window.__otelSessionReplayWeb === this) delete window.__otelSessionReplayWeb;
    },
    checkout() {
      if (retired) return;
      assetsSeen.clear();
      if (stopRecording) record.takeFullSnapshot(true);
      else start();
    },
    stop() {
      if (stopRecording) stopRecording();
      sanitize?.disconnect();
      stopRecording = null;
      buffer = [];
      assetsHashed = [];
      assetQueue = [];
      animationQueue = [];
      if (assetScan !== null) clearTimeout(assetScan);
      assetScan = null;
      if (flushTimer !== null) clearTimeout(flushTimer);
      flushTimer = null;
      if (resumeTimer !== null) clearTimeout(resumeTimer);
      resumeTimer = null;
    },
  };
  const lifecycle = new AbortController();
  let unhookAnimations;
  start();
  if (emitsHere) {
    if (!config.maskText) unhookAnimations = hookAnimations();
    addEventListener("pagehide", flush, { signal: lifecycle.signal });
    addEventListener("resize", () => emitSafeArea(false), { signal: lifecycle.signal });
    addEventListener("pageshow", (event) => {
      if (event.persisted) control.checkout();
    }, { signal: lifecycle.signal });
    document.addEventListener("visibilitychange", () => {
      if (document.visibilityState === "hidden") flush();
    }, { signal: lifecycle.signal });
  }
}

try {
  install();
} catch (error) {
  if (window.console) console.warn("otel session replay: web capture failed to start", error);
}
