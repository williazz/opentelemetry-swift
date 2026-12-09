import { record } from "@rrweb/record";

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
const TEXT_ATTRIBUTES =
  /^(alt|title|placeholder|label|value|abbr|summary|download|aria-(label|description|placeholder|roledescription|valuetext|braillelabel|brailleroledescription))$/;
const URL_ATTRIBUTES = /^(href|src|rr_src|xlink:href|action|formaction|poster|cite|data|background|longdesc|ping|manifest)$/;
const SRCSET_ATTRIBUTES = /^(srcset|imagesrcset)$/;
const RENDERING_META = /^(viewport|color-scheme|supported-color-schemes|theme-color)$/i;
const PERSONAL_SCHEMES = /^(mailto|tel|sms|facetime|facetime-audio):/i;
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
  if (existing) {
    existing.checkout();
    return;
  }
  const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers[config.handler];
  const emitsHere = window.parent === window;
  if (emitsHere && !handler) return;

  let buffer = [];
  let flushTimer = null;
  let tokens = config.bytesPerMinute;
  let refilledAt = Date.now();
  let dropped = null;
  const assetOrigin = location.host ? `${location.protocol}//${location.host}/` : "";
  let assetsHashed = [];
  let resumeTimer = null;
  let stopRecording = null;

  const isSensitive = (element) =>
    !!element && (element.type === "password" || SENSITIVE_AUTOCOMPLETE.test(element.getAttribute("autocomplete") || ""));
  const mask = (text) => text.replace(/\S/g, "*");

  function stripUrl(value) {
    const url = value.trim();
    if (/^(data|blob):/i.test(url)) return value;
    const scheme = PERSONAL_SCHEMES.exec(url);
    if (scheme) return scheme[0] + mask(url.slice(scheme[0].length));
    const end = url.search(/[?#]/);
    return end < 0 ? value : url.slice(0, end);
  }

  const stripCssUrls = (text) =>
    text.includes("url(")
      ? text.replace(/url\(\s*(['"]?)([^'")]*)\1\s*\)/g, (whole, quote, url) =>
          url.trim().startsWith("#") ? whole : `url(${quote}${stripUrl(url)}${quote})`)
      : text;

  function stripCssUrlsDeep(value) {
    if (typeof value === "string") return stripCssUrls(value);
    if (value && typeof value === "object") for (const key in value) value[key] = stripCssUrlsDeep(value[key]);
    return value;
  }

  function hideAttributes(attributes, tagName, svg) {
    for (const name in attributes) {
      const value = attributes[name];
      if (typeof value !== "string") {
        attributes[name] = stripCssUrlsDeep(value);
      } else if (TEXT_ATTRIBUTES.test(name)) {
        attributes[name] = mask(value);
      } else if (name === "content" && tagName === "meta") {
        if (!RENDERING_META.test(attributes.name || "")) attributes[name] = mask(value);
      } else if (SRCSET_ATTRIBUTES.test(name)) {
        attributes[name] = value.replace(/(^|,)(\s*)([^\s,]+)/g, (whole, comma, space, url) => comma + space + stripUrl(url));
      } else if (URL_ATTRIBUTES.test(name)) {
        if (!(svg && value.trim().startsWith("#"))) attributes[name] = stripUrl(value);
      } else {
        attributes[name] = stripCssUrls(value);
      }
    }
  }

  function hideNode(node) {
    if (node.type === 2) hideAttributes(node.attributes, node.tagName, !!node.isSVG);
    else if (node.type === 3 && node.isStyle && node.textContent) node.textContent = stripCssUrls(node.textContent);
    if (node.childNodes) for (const child of node.childNodes) hideNode(child);
  }

  function hide(event) {
    const data = event.data;
    if (!data) return;
    if (event.type === 4 && typeof data.href === "string") {
      data.href = stripUrl(data.href);
    } else if (event.type === 2) {
      hideNode(data.node);
    } else if (event.type === 3 && data.source === 0) {
      for (const add of data.adds || []) hideNode(add.node);
      for (const item of data.attributes || []) {
        const element = record.mirror.getNode(item.id);
        hideAttributes(item.attributes, element && element.localName, !!element && element.namespaceURI === SVG_NAMESPACE);
      }
      for (const text of data.texts || []) if (typeof text.value === "string") text.value = stripCssUrls(text.value);
    } else if (event.type === 3 || event.type === 5) {
      stripCssUrlsDeep(data);
    }
  }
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
    handler.postMessage({ t: now, e: notice });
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
    const message = { t: events.length ? events[0].timestamp : now, e: json };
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
    if (config.blockImages || assetScan !== null || !stopRecording) return;
    assetScan = setTimeout(scanAssets, ASSET_LIMITS.scanMs);
  }

  async function hashAssets() {
    if (assetFetching) return;
    assetFetching = true;
    try {
      while (assetQueue.length && stopRecording) {
        const url = assetQueue.shift();
        try {
          const response = await fetch(url);
          if (!response.ok) continue;
          const buffer = await response.arrayBuffer();
          if (buffer.byteLength > ASSET_LIMITS.bytes) continue;
          const type = (response.headers.get("content-type") || "").split(";")[0].trim();
          const hash = await sha256(buffer);
          const sent = config.maskText && !config.keepsWhole ? stripUrl(url) : url;
          if (stopRecording) assetsHashed.push([sent.startsWith(assetOrigin) ? sent.slice(assetOrigin.length) : sent, hash, type]);
        } catch (error) {}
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
        try {
          animationNumber(animation);
          queueAnimation({ element: this, animation, attempt: 0 });
        } catch (error) {}
        return animation;
      },
    }.animate;
    Object.defineProperty(animate, "length", { value: original.length });
    Object.defineProperty(proto, "animate", { ...Object.getOwnPropertyDescriptor(proto, "animate"), value: animate });
  }

  function emit(event) {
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
    if (config.maskText && !config.keepsWhole) hide(event);
    buffer.push(event);
    if (event.type === 2 || buffer.length >= config.maximumBatchEvents) flush();
    else if (flushTimer === null) flushTimer = setTimeout(flush, config.flushMs);
  }

  function start() {
    if (stopRecording) return;
    stopRecording =
      record({
        emit: emitsHere ? emit : undefined,
        recordCrossOriginIframes: true,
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
          headMetaDescKeywords: !!config.maskText && !config.keepsWhole,
        },
        maskInputOptions: MASKED_INPUTS,
        maskInputFn: (text, element) => (isSensitive(element) ? "***" : config.maskInputs ? mask(text) : text),
        maskTextSelector: config.maskText ? "*" : null,
        blockSelector: config.blockImages ? IMAGES : null,
      }) || null;
  }

  window.__otelSessionReplayWeb = {
    checkout() {
      assetsSeen.clear();
      if (stopRecording) record.takeFullSnapshot(true);
      else start();
    },
    stop() {
      if (stopRecording) stopRecording();
      stopRecording = null;
      buffer = [];
      assetsHashed = [];
      if (resumeTimer !== null) clearTimeout(resumeTimer);
      resumeTimer = null;
    },
  };
  start();
  if (emitsHere) {
    hookAnimations();
    addEventListener("pagehide", flush);
    addEventListener("resize", () => emitSafeArea(false));
    addEventListener("pageshow", (event) => {
      if (event.persisted) window.__otelSessionReplayWeb.checkout();
    });
    document.addEventListener("visibilitychange", () => {
      if (document.visibilityState === "hidden") flush();
    });
  }
}

try {
  install();
} catch (error) {
  if (window.console) console.warn("otel session replay: web capture failed to start", error);
}
