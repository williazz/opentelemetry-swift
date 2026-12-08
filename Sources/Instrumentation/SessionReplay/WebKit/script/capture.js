import { record } from "@rrweb/record";

const config = __OTEL_SESSION_REPLAY_WEB_CONFIG__;
const SENSITIVE_AUTOCOMPLETE = /\b(one-time-code|current-password|new-password|cc-number|cc-csc|cc-exp)\b/;
const IMAGES = "img,picture,video,canvas,svg image,embed,object";
const SAFE_AREA_SETTLE_MS = [250, 1000, 3000];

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

  function emit(event) {
    if (event.type === 2) {
      setTimeout(() => emitSafeArea(true), 0);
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
