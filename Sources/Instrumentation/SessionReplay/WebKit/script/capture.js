import { record } from "@rrweb/record";

const config = __OTEL_SESSION_REPLAY_WEB_CONFIG__;
const SENSITIVE_AUTOCOMPLETE = /\b(one-time-code|current-password|new-password|cc-number|cc-csc|cc-exp)\b/;
const IMAGES = "img,picture,video,canvas,svg image,embed,object";
const SAFE_AREA_SETTLE_MS = [250, 1000, 3000];
const ANIMATION_BATCH_MS = 100;
const ANIMATION_ID_ATTEMPTS = 3;
const KEYFRAME_DEFAULTS = { offset: null, easing: "linear", composite: "auto" };
const TIMING_DEFAULTS = { delay: 0, endDelay: 0, iterations: 1, iterationStart: 0, direction: "normal", easing: "linear", fill: "auto" };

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
  let resumeTimer = null;
  let stopRecording = null;

  const isSensitive = (element) =>
    !!element && (element.type === "password" || SENSITIVE_AUTOCOMPLETE.test(element.getAttribute("autocomplete") || ""));
  const mask = (text) => text.replace(/\S/g, "*");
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
    const bytes = utf8Bytes(json);
    if (dropped || tokens <= 0) {
      dropped = dropped || { events: 0, bytes: 0, since: events[0].timestamp };
      dropped.events += events.length;
      dropped.bytes += bytes;
      scheduleResume();
      return;
    }
    tokens -= bytes;
    handler.postMessage({ t: events[0].timestamp, e: json });
  }

  function flush() {
    if (flushTimer !== null) {
      clearTimeout(flushTimer);
      flushTimer = null;
    }
    if (buffer.length === 0) return;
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
        },
        maskAllInputs: true,
        maskInputFn: (text, element) => (isSensitive(element) ? "***" : config.maskInputs ? mask(text) : text),
        maskTextSelector: config.maskText ? "*" : null,
        blockSelector: config.blockImages ? IMAGES : null,
      }) || null;
  }

  window.__otelSessionReplayWeb = {
    checkout() {
      if (stopRecording) record.takeFullSnapshot(true);
      else start();
    },
    stop() {
      if (stopRecording) stopRecording();
      stopRecording = null;
      buffer = [];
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
