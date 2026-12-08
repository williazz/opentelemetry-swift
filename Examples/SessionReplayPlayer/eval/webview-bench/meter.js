(() => {
  if (window.__meter) return;
  const meter = { totalMs: 0, longestMs: 0, calls: 0, longFrames: 0, frames: 0, startedAt: 0, depth: 0 };
  window.__meter = meter;
  const now = performance.now.bind(performance);

  const timed = (fn) => function (...args) {
    if (meter.depth > 0) return fn.apply(this, args);
    meter.depth++;
    const t0 = now();
    try {
      return fn.apply(this, args);
    } finally {
      meter.depth--;
      const ms = now() - t0;
      meter.totalMs += ms;
      meter.calls++;
      if (ms > meter.longestMs) meter.longestMs = ms;
    }
  };
  meter.run = (fn) => timed(fn)();

  const NativeMutationObserver = window.MutationObserver;
  function MutationObserver(callback) {
    return new NativeMutationObserver(meter.depth > 0 ? timed(callback) : callback);
  }
  MutationObserver.prototype = NativeMutationObserver.prototype;
  NativeMutationObserver.prototype.constructor = MutationObserver;
  MutationObserver.toString = () => 'function MutationObserver() {\n    [native code]\n}';
  window.MutationObserver = MutationObserver;

  const wrapped = new WeakMap();
  const nativeAdd = EventTarget.prototype.addEventListener;
  const nativeRemove = EventTarget.prototype.removeEventListener;
  const listenerFor = (listener) => {
    if (!wrapped.has(listener)) {
      wrapped.set(listener, typeof listener === 'function'
        ? timed(listener)
        : timed(function (event) { return listener.handleEvent(event); }));
    }
    return wrapped.get(listener);
  };
  EventTarget.prototype.addEventListener = function (type, listener, options) {
    if (meter.depth > 0 && listener) return nativeAdd.call(this, type, listenerFor(listener), options);
    return nativeAdd.call(this, type, listener, options);
  };
  EventTarget.prototype.removeEventListener = function (type, listener, options) {
    if (listener && wrapped.has(listener)) nativeRemove.call(this, type, wrapped.get(listener), options);
    return nativeRemove.call(this, type, listener, options);
  };
  EventTarget.prototype.addEventListener.toString = () => 'function addEventListener() {\n    [native code]\n}';
  EventTarget.prototype.removeEventListener.toString = () => 'function removeEventListener() {\n    [native code]\n}';

  const nativeSetTimeout = window.setTimeout;
  window.setTimeout = function (handler, ...rest) {
    if (meter.depth > 0 && typeof handler === 'function') return nativeSetTimeout.call(window, timed(handler), ...rest);
    return nativeSetTimeout.call(window, handler, ...rest);
  };
  const nativeRaf = window.requestAnimationFrame;
  window.requestAnimationFrame = function (callback) {
    return nativeRaf.call(window, meter.depth > 0 ? timed(callback) : callback);
  };

  if (window === window.top) {
    let last = 0;
    const tick = (t) => {
      if (last && t - last > 50) meter.longFrames++;
      meter.frames++;
      last = t;
      nativeRaf.call(window, tick);
    };
    nativeRaf.call(window, tick);
  }
})();
