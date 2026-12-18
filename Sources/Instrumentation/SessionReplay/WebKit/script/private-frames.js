const MAX_FRAME_BYTES = 2_000_000;
const MAX_PENDING = 32;
const TYPE = "otel.replay.frame";

export function privateFrames(generation, sanitize, active) {
  const encoder = new TextEncoder();
  const decoder = new TextDecoder();
  let key;
  let queue = Promise.resolve();
  let pending = 0;

  function frameKey() {
    return key ??= crypto.subtle.digest("SHA-256", encoder.encode(`${TYPE}:${generation}`))
      .then((digest) => crypto.subtle.importKey("raw", digest, "AES-GCM", false, ["encrypt", "decrypt"]));
  }

  function enqueue(work) {
    if (!active() || pending >= MAX_PENDING) return;
    pending++;
    queue = queue.then(() => active() && work()).catch(() => {}).finally(() => { pending--; });
  }

  return {
    send(message) {
      if (message.event.type !== 2 && message.event.type !== 3) return;
      if (!sanitize(message.event)) return;
      const data = encoder.encode(JSON.stringify(message));
      if (data.length > MAX_FRAME_BYTES) return;
      enqueue(async () => {
        const iv = crypto.getRandomValues(new Uint8Array(12));
        const body = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await frameKey(), data);
        if (active()) window.parent.postMessage({ type: TYPE, iv, body }, "*");
      });
    },
    receive({ data, source, origin }, deliver) {
      if (data?.type !== TYPE || !(data.iv instanceof Uint8Array) || data.iv.length !== 12 ||
          !(data.body instanceof ArrayBuffer) || data.body.byteLength > MAX_FRAME_BYTES + 16) return;
      enqueue(async () => {
        const message = await crypto.subtle.decrypt({ name: "AES-GCM", iv: data.iv }, await frameKey(), data.body);
        if (active()) deliver({ data: JSON.parse(decoder.decode(message)), source, origin });
      });
    },
  };
}
