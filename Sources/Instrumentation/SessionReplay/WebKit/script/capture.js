import { record } from "@rrweb/record";

const config = __OTEL_SESSION_REPLAY_WEB_CONFIG__;
const SENSITIVE_AUTOCOMPLETE = /\b(one-time-code|current-password|new-password|cc-number|cc-csc|cc-exp)\b/;
const IMAGES = "img,picture,video,canvas,svg image,embed,object";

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
  let windowStart = 0;
  let windowBytes = 0;
  let dropped = null;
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

  function admit(bytes, now) {
    if (now - windowStart >= 60000) {
      windowStart = now;
      windowBytes = 0;
    }
    if (windowBytes > 0 && windowBytes + bytes > config.bytesPerMinute) return false;
    windowBytes += bytes;
    return true;
  }

  function post(events) {
    const now = Date.now();
    if (dropped && now - windowStart >= 60000) {
      const lost = dropped;
      dropped = null;
      const notice = JSON.stringify([{ type: 5, timestamp: now, data: { tag: "otel.replay.dropped", payload: lost } }]);
      admit(utf8Bytes(notice), now);
      handler.postMessage({ t: now, e: notice });
      record.takeFullSnapshot(true);
      return;
    }
    const json = JSON.stringify(events);
    const bytes = utf8Bytes(json);
    if (dropped || !admit(bytes, now)) {
      dropped = dropped || { events: 0, bytes: 0, since: events[0].timestamp };
      dropped.events += events.length;
      dropped.bytes += bytes;
      return;
    }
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

  function emit(event) {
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
        sampling: { mousemove: false, mouseInteraction: false, scroll: 100, media: 800, input: "last" },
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
        maskInputFn: (text, element) => (config.maskInputs || isSensitive(element) ? mask(text) : text),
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
    },
  };
  start();
  if (emitsHere) {
    addEventListener("pagehide", flush);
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
