import {
  DEFAULT_MAX_TWEEN_MS,
  PlaybackClock,
  animationKey,
  buildTimeline,
  isReplayLoader,
  loadAnimation,
  timelineAssets,
  listSessions,
  playbackStateAt,
  readReplaySource,
  touchesNear,
  webViewLayers,
  type Animation,
  type AnimationOrigin,
  tileUrl,
  type MapTileSource,
  type PlaybackState,
  type ReplayRecord,
  type ReplaySource,
  type SessionSummary,
  type Timeline,
} from "@otel-session-replay/core";
import { DEFAULT_TOUCH_MS, renderAt, renderState, type RenderAtOptions } from "@otel-session-replay/core/render";
import type { WebViewOverlay } from "@otel-session-replay/web";

export const TAG_NAME = "otel-session-replay";

/** Where one animated image the session shows was drawn from: fetched (`store` or `url`) or the recorded frame. */
export interface AnimatedImageSource {
  key: string;
  origin: AnimationOrigin | "recorded" | "loading";
  url?: string;
}

const MAX_ANIMATION_BYTES = 20 * 1024 * 1024;

/** `detail` of the `timeupdate`, `screenchange`, `play`, `pause`, `ended` and `loadedmetadata` events. */
export interface ReplayEventDetail {
  /** Seconds since the session's first frame. */
  currentTime: number;
  /** Seconds from the first frame to the last. */
  duration: number;
  /** The screen shown, from `app.screen.name` or the top view controller. */
  screen: string | null;
  sessionId: string | null;
}

export interface ReplayErrorDetail {
  error: Error;
}

export interface OtelSessionReplayEventMap {
  loadedmetadata: CustomEvent<ReplayEventDetail>;
  progress: CustomEvent<ReplayEventDetail>;
  timeupdate: CustomEvent<ReplayEventDetail>;
  screenchange: CustomEvent<ReplayEventDetail>;
  play: CustomEvent<ReplayEventDetail>;
  pause: CustomEvent<ReplayEventDetail>;
  ended: CustomEvent<ReplayEventDetail>;
  error: CustomEvent<ReplayErrorDetail>;
}

/** A point of interest on the scrubber. */
export interface ReplayMarker {
  /** `tap`: a touch; `navigation`: a new screen; `error`: records lost in a sequence gap. */
  kind: "tap" | "navigation" | "error";
  /** Seconds since the session's first frame. */
  time: number;
  label: string;
}

/**
 * Draws the replay at `timeMs` (epoch milliseconds) on a canvas cleared to its origin, in place of `renderAt`,
 * with the same arguments. Its return value is ignored.
 */
export type ReplayRenderer = (ctx: CanvasRenderingContext2D, timeline: Timeline, timeMs: number, options: RenderAtOptions) => unknown;

const STYLE = `
:host { display: block; position: relative; height: 600px; color: #fff; font: 13px/1.3 system-ui, -apple-system, "Segoe UI", sans-serif;
  --otel-replay-accent: #0072B2; --otel-replay-background: #141414; --otel-replay-device-radius: 28px; --otel-replay-device-border: #3a3a40;
  --otel-replay-beside-gap: 16px;
  -webkit-tap-highlight-color: transparent; }
:host([hidden]) { display: none; }
:host(:fullscreen) { width: 100%; height: 100%; }
:host(:-webkit-full-screen) { width: 100%; height: 100%; }
.root { position: relative; height: 100%; overflow: hidden; background: var(--otel-replay-background); border-radius: 8px; user-select: none; -webkit-user-select: none; }
:host(:fullscreen) .root { border-radius: 0; }
.root.idle { cursor: none; }
.stage { position: absolute; inset: 12px; display: flex; align-items: center; justify-content: center; gap: var(--otel-replay-beside-gap); }
::slotted([slot=beside]) { flex: none; display: block; box-sizing: border-box; height: var(--otel-replay-view-height); max-width: calc(50% - var(--otel-replay-beside-gap) / 2);
  object-fit: contain; border-radius: var(--otel-replay-device-radius); box-shadow: 0 0 0 1px var(--otel-replay-device-border); }
.view-stack { position: relative; flex: none; }
.web-layers { position: absolute; inset: 0; overflow: hidden; pointer-events: none; border-radius: var(--otel-replay-device-radius); }
.web-layers canvas { position: absolute; left: 0; top: 0; width: 100%; height: 100%; }
canvas.view { display: block; border-radius: var(--otel-replay-device-radius); box-shadow: 0 0 0 1px var(--otel-replay-device-border); background: #fff; }
.message { position: absolute; inset: 0; display: grid; place-items: center; color: #c7c7cc; text-align: center; padding: 16px; }
.message[hidden] { display: none; }
button { font: inherit; color: inherit; background: none; border: 0; margin: 0; padding: 0; cursor: pointer; display: grid; place-items: center; border-radius: 6px; }
button:focus-visible, .scrub:focus-visible, [role=menuitemradio]:focus-visible { outline: 2px solid #fff; outline-offset: 2px; }
svg { width: 24px; height: 24px; fill: currentColor; pointer-events: none; }
.big { position: absolute; left: 50%; top: 50%; width: 72px; height: 72px; margin: -36px 0 0 -36px; border-radius: 50%; background: rgba(0,0,0,.55);
  box-shadow: 0 0 0 1px rgba(255,255,255,.25); transition: opacity .2s ease, transform .2s ease; }
.big svg { width: 40px; height: 40px; }
.big:hover { transform: scale(1.08); background: rgba(0,0,0,.7); }
.controls { position: absolute; left: 0; right: 0; bottom: 0; padding: 40px 16px 10px; background: linear-gradient(to bottom, transparent, rgba(0,0,0,.85));
  transition: opacity .25s ease, transform .25s ease; }
.idle .controls, .idle .big { opacity: 0; pointer-events: none; }
.idle .controls { transform: translateY(8px); }
.nocontrols .controls, .nocontrols .big { display: none; }
.scrub { position: relative; height: 24px; cursor: pointer; touch-action: none; outline: none; border-radius: 4px; }
.track { position: absolute; left: 0; right: 0; top: 10px; height: 4px; background: rgba(255,255,255,.28); border-radius: 2px; transition: height .15s ease, top .15s ease; }
.scrub:hover .track, .scrub.dragging .track { top: 9px; height: 6px; }
.buffered, .played { position: absolute; left: 0; top: 0; bottom: 0; border-radius: inherit; }
.buffered { background: rgba(255,255,255,.4); }
.played { background: var(--otel-replay-accent); }
.knob { position: absolute; top: 5px; width: 14px; height: 14px; margin-left: -7px; border-radius: 50%; background: var(--otel-replay-accent); box-shadow: 0 0 0 2px #fff;
  transform: scale(0); transition: transform .15s ease; pointer-events: none; }
.scrub:hover .knob, .scrub:focus-visible .knob, .scrub.dragging .knob { transform: scale(1); }
.markers { position: absolute; left: 0; right: 0; top: 0; bottom: 0; pointer-events: none; }
.nomarks .markers { display: none; }
.marker { position: absolute; top: 12px; transform: translate(-50%, -50%); }
.marker.tap { width: 6px; height: 6px; border-radius: 50%; background: #56B4E9; box-shadow: 0 0 0 1px rgba(0,0,0,.6); }
.marker.navigation { width: 2px; height: 12px; background: #E69F00; box-shadow: 0 0 0 1px rgba(0,0,0,.6); }
.marker.error { width: 8px; height: 8px; background: #D55E00; transform: translate(-50%, -50%) rotate(45deg); box-shadow: 0 0 0 1px rgba(0,0,0,.6); }
.preview { position: absolute; bottom: 30px; display: grid; justify-items: center; gap: 4px; pointer-events: none; }
.preview[hidden] { display: none; }
.preview canvas { display: block; border-radius: 8px; box-shadow: 0 0 0 2px #fff, 0 4px 16px rgba(0,0,0,.5); background: #fff; }
.preview-text { background: rgba(0,0,0,.8); border-radius: 4px; padding: 2px 6px; font-variant-numeric: tabular-nums; white-space: nowrap; max-width: 220px; overflow: hidden; text-overflow: ellipsis; }
.row { display: flex; align-items: center; gap: 4px; margin-top: 4px; }
.row button { width: 40px; height: 40px; }
.row button:hover { background: rgba(255,255,255,.12); }
.time { font-variant-numeric: tabular-nums; white-space: nowrap; margin: 0 8px; }
.screen { flex: 1 1 auto; min-width: 0; text-align: center; color: #d0d0d5; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.marks[aria-pressed=false] { opacity: .55; }
.speedwrap { position: relative; }
.row .speed { width: auto; min-width: 44px; padding: 0 8px; font-weight: 600; font-variant-numeric: tabular-nums; }
.menu { position: absolute; right: 0; bottom: 46px; min-width: 112px; padding: 6px; background: rgba(28,28,30,.96); border-radius: 8px; box-shadow: 0 8px 24px rgba(0,0,0,.5); }
.menu[hidden] { display: none; }
.menu-title { padding: 4px 10px 6px; color: #a1a1a6; font-size: 12px; }
.menu [role=menuitemradio] { width: 100%; height: 34px; padding: 0 10px; display: flex; align-items: center; gap: 8px; font-variant-numeric: tabular-nums; }
[role=menuitemradio]:hover { background: rgba(255,255,255,.12); }
[role=menuitemradio]::before { content: ""; width: 14px; }
[role=menuitemradio][aria-checked=true]::before { content: "✓"; }
.fs[hidden] { display: none; }
@media (pointer: coarse) {
  .row button { width: 48px; height: 48px; }
  .scrub { height: 32px; }
  .track { top: 14px; } .scrub:hover .track, .scrub.dragging .track { top: 13px; }
  .knob { top: 9px; } .marker { top: 16px; }
  .big { width: 88px; height: 88px; margin: -44px 0 0 -44px; }
}
@media (prefers-reduced-motion: reduce) {
  .controls, .big, .track, .knob { transition: none; }
}
`;

const SPEEDS = [0.5, 0.75, 1, 1.25, 1.5, 2, 4];
const SKIP_SECONDS = 10;
const HIDE_CONTROLS_AFTER_MS = 2500;
const TAP_GAP_MS = 1000;

const icon = (path: string) => `<svg viewBox="0 0 24 24" aria-hidden="true">${path}</svg>`;
const REPLAY_ARROW = '<path d="M12 5V1L7 6l5 5V7c3.31 0 6 2.69 6 6s-2.69 6-6 6-6-2.69-6-6H4c0 4.42 3.58 8 8 8s8-3.58 8-8-3.58-8-8-8z"/>';
const TEN = '<text x="12" y="16.2" font-size="7" font-weight="700" text-anchor="middle" font-family="system-ui, sans-serif">10</text>';
const ICONS = {
  play: icon('<path d="M8 5v14l11-7z"/>'),
  pause: icon('<path d="M6 5h4v14H6zm8 0h4v14h-4z"/>'),
  back: icon(REPLAY_ARROW + TEN),
  forward: icon(`<g transform="translate(24 0) scale(-1 1)">${REPLAY_ARROW}</g>${TEN}`),
  markers: icon('<path d="M17 3H7c-1.1 0-2 .9-2 2v16l7-3 7 3V5c0-1.1-.9-2-2-2z"/>'),
  fullscreen: icon('<path d="M7 14H5v5h5v-2H7v-3zm-2-4h2V7h3V5H5v5zm12 7h-3v2h5v-5h-2v3zM14 5v2h3v3h2V5h-5z"/>'),
  exitFullscreen: icon('<path d="M5 16h3v3h2v-5H5v2zm3-8H5v2h5V5H8v3zm6 11h2v-3h3v-2h-5v5zm2-11V5h-2v5h5V8h-3z"/>'),
};

type FullscreenDocument = Document & { webkitFullscreenElement?: Element | null; webkitFullscreenEnabled?: boolean; webkitExitFullscreen?: () => void };
type FullscreenElement = HTMLElement & { webkitRequestFullscreen?: () => void };

const HTMLElementBase: typeof HTMLElement =
  typeof HTMLElement === "undefined" ? (class {} as unknown as typeof HTMLElement) : HTMLElement;

function formatTime(seconds: number): string {
  const s = Math.max(0, seconds);
  return `${Math.floor(s / 60)}:${Math.floor(s % 60).toString().padStart(2, "0")}`;
}

/** Derives the scrubber's markers: taps, screen changes and sequence gaps. */
export function replayMarkers(timeline: Timeline): ReplayMarker[] {
  const at = (ms: number) => (ms - timeline.startMs) / 1000;
  const out: ReplayMarker[] = [];
  let lastTouchMs = -Infinity;
  for (const touch of timeline.touches) {
    if (touch.phase === 0 || (touch.phase === 2 && touch.timeMs - lastTouchMs > TAP_GAP_MS)) out.push({ kind: "tap", time: at(touch.timeMs), label: "Tap" });
    lastTouchMs = touch.timeMs;
  }
  let screen = timeline.frames[0]?.screen ?? null;
  for (const frame of timeline.frames) {
    if (frame.screen && frame.screen !== screen) out.push({ kind: "navigation", time: at(frame.timeMs), label: frame.screen });
    screen = frame.screen;
  }
  for (const [after, before] of timeline.gaps) {
    const frame = timeline.frames.find((f) => f.sequence !== undefined && f.sequence >= before);
    const lost = before - after - 1;
    if (frame) out.push({ kind: "error", time: at(frame.timeMs), label: `${lost} record${lost === 1 ? "" : "s"} lost` });
  }
  return out.sort((a, b) => a.time - b.time);
}

/**
 * `<otel-session-replay>` plays one session of OpenTelemetry session replay records on a canvas, tweening
 * wireframes between captured frames at the display's refresh rate.
 */
export class OtelSessionReplayElement extends HTMLElementBase {
  static readonly observedAttributes = ["src", "session-id", "speed", "loop", "hide-controls", "tween-ms", "map-tiles", "assets"];

  #source: ReplaySource | null = null;
  #records: ReplayRecord[] = [];
  #sessions: SessionSummary[] = [];
  #timeline: Timeline | null = null;
  #clock: PlaybackClock | null = null;
  #rate = 1;
  #images = new Map<string, HTMLImageElement>();
  #animations = new Map<string, Animation>();
  #animationSources = new Map<string, AnimatedImageSource>();
  #animationGeneration = 0;
  #tiles = new Map<string, HTMLImageElement>();
  #abort: AbortController | null = null;
  #frameRequest = 0;
  #lastTimeUpdate = -Infinity;
  #lastScreen: string | null | undefined = undefined;
  #pausedByVisibility = false;
  #autoplayPending = false;
  #scrubbing = false;
  #fitScale = 1;
  #dpr = 1;
  #markers: ReplayMarker[] = [];
  #showMarkers = true;
  #idle = false;
  #hideTimer: ReturnType<typeof setTimeout> | undefined;
  #pointerOverControls = false;
  #previewRequest = 0;
  #renderer: ReplayRenderer | null = null;
  #webOverlay: WebViewOverlay | null = null;
  #webOverlayLoading = false;
  #upperCanvases: HTMLCanvasElement[] = [];
  #ui: {
    root: ShadowRoot;
    frame: HTMLDivElement;
    stage: HTMLDivElement;
    beside: HTMLSlotElement;
    canvas: HTMLCanvasElement;
    webLayers: HTMLDivElement;
    message: HTMLDivElement;
    big: HTMLButtonElement;
    controls: HTMLDivElement;
    scrub: HTMLDivElement;
    buffered: HTMLDivElement;
    played: HTMLDivElement;
    knob: HTMLDivElement;
    markerLayer: HTMLDivElement;
    preview: HTMLDivElement;
    previewCanvas: HTMLCanvasElement;
    previewText: HTMLDivElement;
    play: HTMLButtonElement;
    back: HTMLButtonElement;
    forward: HTMLButtonElement;
    time: HTMLSpanElement;
    screen: HTMLSpanElement;
    marks: HTMLButtonElement;
    speed: HTMLButtonElement;
    menu: HTMLDivElement;
    fullscreen: HTMLButtonElement;
  } | null = null;
  #onFullscreenChange = () => this.#syncFullscreenButton();
  #resizeObserver: ResizeObserver | null = null;
  #onVisibility = () => this.#handleVisibility();
  #media: HTMLMediaElement | null = null;
  #mediaStartMs = 0;
  #mediaListeners: AbortController | null = null;

  // Attribute-backed properties

  /** The URL of a session file or OTLP log export. Reflects the `src` attribute. */
  get src(): string {
    return this.getAttribute("src") ?? "";
  }
  set src(value: string) {
    this.setAttribute("src", value);
  }

  /** The `session.id` to play when the source holds several. Reflects `session-id`; default the earliest. */
  get sessionId(): string | null {
    return this.getAttribute("session-id") ?? this.#timeline?.sessionId ?? null;
  }
  set sessionId(value: string | null) {
    if (value == null) this.removeAttribute("session-id");
    else this.setAttribute("session-id", value);
  }

  get autoplay(): boolean {
    return this.hasAttribute("autoplay");
  }
  set autoplay(value: boolean) {
    this.toggleAttribute("autoplay", value);
  }

  get loop(): boolean {
    return this.hasAttribute("loop");
  }
  set loop(value: boolean) {
    this.toggleAttribute("loop", value);
  }

  get hideControls(): boolean {
    return this.hasAttribute("hide-controls");
  }
  set hideControls(value: boolean) {
    this.toggleAttribute("hide-controls", value);
  }

  /** Longest tween between frames, in milliseconds; `0` steps. Reflects `tween-ms`. Default 450. */
  get tweenMs(): number {
    const v = Number(this.getAttribute("tween-ms"));
    return this.hasAttribute("tween-ms") && Number.isFinite(v) && v >= 0 ? v : DEFAULT_MAX_TWEEN_MS;
  }
  set tweenMs(value: number) {
    this.setAttribute("tween-ms", String(value));
  }

  /**
   * Where to fetch the animated images a session links, with `{h}` standing for the SHA-256 the app sent, such as
   * `https://example.org/assets/{h}.gif`. Images that also carry the URL the app loaded fall back to it; anything
   * that can't be fetched with CORS keeps the recorded frame. Reflects `assets`.
   */
  get assets(): string | null {
    return this.getAttribute("assets");
  }
  set assets(value: string | null) {
    if (value == null) this.removeAttribute("assets");
    else this.setAttribute("assets", value);
  }

  /** Where each animated image the session shows is drawn from. */
  get animatedImages(): readonly AnimatedImageSource[] {
    return [...this.#animationSources.values()];
  }

  // Source

  /**
   * What to play: a URL, a `File` or `Blob`, bytes, an array of replay records, a session file object, or an
   * async loader that returns pages. Setting it replaces `src`.
   */
  get source(): ReplaySource | null {
    return this.#source ?? (this.src || null);
  }
  set source(value: ReplaySource | null) {
    this.#source = value;
    if (this.isConnected) this.load();
  }

  // Playback

  get playbackRate(): number {
    return this.#rate;
  }
  set playbackRate(rate: number) {
    if (!(rate > 0) || !Number.isFinite(rate)) return;
    this.#rate = rate;
    if (this.#clock) this.#clock.playbackRate = rate;
    if (this.#media && this.#media.playbackRate !== rate) this.#media.playbackRate = rate;
    if (this.#ui) this.#syncSpeedSelect();
    if (this.getAttribute("speed") !== String(rate)) this.setAttribute("speed", String(rate));
  }

  get paused(): boolean {
    if (this.#media) return this.#media.paused;
    return !this.#clock?.playing;
  }

  get ended(): boolean {
    if (this.#media) return this.#media.ended;
    return !!this.#clock?.ended;
  }

  /** Seconds since the session's first frame. Setting it seeks. */
  get currentTime(): number {
    if (!this.#clock) return 0;
    return (this.#clock.time() - this.#clock.startMs) / 1000;
  }
  set currentTime(seconds: number) {
    this.seek(seconds);
  }

  /** Seconds from the first frame to the last; `NaN` before a session loads. */
  get duration(): number {
    return this.#clock ? this.#clock.durationMs / 1000 : NaN;
  }

  /** The screen shown now. */
  get screen(): string | null {
    if (!this.#timeline || !this.#clock) return null;
    return playbackStateAt(this.#timeline, this.#clock.time(), { maxTweenMs: this.tweenMs })?.screen ?? null;
  }

  /** The sessions in the loaded records, earliest first. */
  get sessions(): readonly SessionSummary[] {
    return this.#sessions;
  }

  /** The timeline being played, or `null` before one loads. */
  get timeline(): Timeline | null {
    return this.#timeline;
  }

  /** The scrubber's markers: taps, screen changes and lost records, earliest first. */
  get markers(): readonly ReplayMarker[] {
    return this.#markers;
  }

  /** Draws the replay in place of the built-in `renderAt`, such as another renderer version; `null` restores it. */
  get renderer(): ReplayRenderer | null {
    return this.#renderer;
  }
  set renderer(value: ReplayRenderer | null) {
    this.#renderer = value;
    this.#draw();
  }

  play(): Promise<void> {
    if (this.#media) return this.#media.play();
    if (!this.#clock) {
      this.#autoplayPending = true;
      return Promise.resolve();
    }
    if (this.#clock.playing) return Promise.resolve();
    this.#clock.play();
    this.#pausedByVisibility = false;
    this.#emit("play");
    this.#syncPlayButton();
    this.#startLoop();
    return Promise.resolve();
  }

  pause(): void {
    this.#autoplayPending = false;
    if (this.#media) {
      this.#media.pause();
      return;
    }
    if (!this.#clock?.playing) return;
    this.#clock.pause();
    this.#emit("pause");
    this.#syncPlayButton();
    this.#draw();
  }

  /** Moves to `seconds` since the first frame. */
  seek(seconds: number): void {
    if (!this.#clock || !Number.isFinite(seconds)) return;
    this.#clock.seek(this.#clock.startMs + seconds * 1000);
    this.#lastTimeUpdate = -Infinity;
    if (this.#media) {
      this.#media.currentTime = Math.max(0, (this.#clock.time() - this.#mediaStartMs) / 1000);
      this.#draw(this.#clock.time());
    } else this.#draw();
  }

  /**
   * Plays in step with `media`, such as the screen recording of the same session: the replay shows session
   * time `startEpochMs + media.currentTime * 1000`, drawn on each video frame the media presents, and
   * `play()`, `pause()`, `seek()` and `playbackRate` act on the media. The element's own clock stops, so the
   * two can't drift apart through buffering, a hidden tab or a speed change. `null` returns to the element's
   * own clock at the time shown.
   */
  syncTo(media: HTMLMediaElement | null, options?: { startEpochMs: number }): void {
    this.#mediaListeners?.abort();
    this.#mediaListeners = null;
    this.#media = null;
    if (!media) {
      this.#syncPlayButton();
      return;
    }
    if (!options || !Number.isFinite(options.startEpochMs)) throw new TypeError("syncTo needs options.startEpochMs, the session time at media time 0");
    this.#clock?.pause();
    this.#pausedByVisibility = false;
    this.#media = media;
    this.#mediaStartMs = options.startEpochMs;
    const listeners = (this.#mediaListeners = new AbortController());
    const on = (type: string, handler: () => void) => media.addEventListener(type, handler, { signal: listeners.signal });
    on("play", () => {
      this.#emit("play");
      this.#syncPlayButton();
      if (!("requestVideoFrameCallback" in media)) this.#startLoop();
    });
    on("pause", () => {
      this.#emit("pause");
      this.#syncPlayButton();
      this.#draw();
    });
    on("ended", () => {
      this.#syncPlayButton();
      this.#emit("ended");
    });
    on("seeked", () => this.#draw());
    on("ratechange", () => {
      if (media.playbackRate > 0) this.playbackRate = media.playbackRate;
    });
    if ("requestVideoFrameCallback" in media) {
      const video = media as HTMLVideoElement;
      const onFrame = (_now: number, frame: VideoFrameCallbackMetadata) => {
        if (this.#media !== video) return;
        this.#draw(this.#mediaSessionMs(frame.mediaTime));
        video.requestVideoFrameCallback(onFrame);
      };
      video.requestVideoFrameCallback(onFrame);
    }
    if (media.playbackRate > 0) this.playbackRate = media.playbackRate;
    this.#syncPlayButton();
    this.#draw();
  }

  /** The media this element follows, or `null` when it plays on its own clock. */
  get syncedMedia(): HTMLMediaElement | null {
    return this.#media;
  }

  /** (Re)loads `source` or `src`. Called for you when either changes. */
  load(): void {
    this.#abort?.abort();
    const source = this.source;
    this.#reset();
    if (!source) {
      this.#showMessage("No session");
      return;
    }
    const abort = (this.#abort = new AbortController());
    this.#showMessage("Loading session…");
    this.#autoplayPending ||= this.autoplay;
    readReplaySource(source, (records) => this.#append(records), {
      sessionId: this.getAttribute("session-id") ?? undefined,
      signal: abort.signal,
    }).catch((error: unknown) => {
      if (abort.signal.aborted) return;
      const err = error instanceof Error ? error : new Error(String(error));
      this.#showMessage(`Could not load the session: ${err.message}`);
      this.dispatchEvent(new CustomEvent<ReplayErrorDetail>("error", { detail: { error: err } }));
    });
  }

  override addEventListener<K extends keyof OtelSessionReplayEventMap>(
    type: K,
    listener: (this: OtelSessionReplayElement, ev: OtelSessionReplayEventMap[K]) => unknown,
    options?: boolean | AddEventListenerOptions,
  ): void;
  override addEventListener(type: string, listener: EventListenerOrEventListenerObject, options?: boolean | AddEventListenerOptions): void;
  override addEventListener(type: string, listener: EventListenerOrEventListenerObject, options?: boolean | AddEventListenerOptions): void {
    super.addEventListener(type, listener, options);
  }

  // Lifecycle

  connectedCallback(): void {
    this.#ensureUi();
    document.addEventListener("visibilitychange", this.#onVisibility);
    document.addEventListener("fullscreenchange", this.#onFullscreenChange);
    document.addEventListener("webkitfullscreenchange", this.#onFullscreenChange);
    const speed = Number(this.getAttribute("speed"));
    if (speed > 0) this.playbackRate = speed;
    if (!this.#timeline) this.load();
    else this.#draw();
  }

  disconnectedCallback(): void {
    document.removeEventListener("visibilitychange", this.#onVisibility);
    document.removeEventListener("fullscreenchange", this.#onFullscreenChange);
    document.removeEventListener("webkitfullscreenchange", this.#onFullscreenChange);
    clearTimeout(this.#hideTimer);
    cancelAnimationFrame(this.#frameRequest);
    this.#frameRequest = 0;
    if (this.#clock?.playing && !this.#media) this.pause();
  }

  attributeChangedCallback(name: string, oldValue: string | null, value: string | null): void {
    if (oldValue === value || !this.isConnected) return;
    if (name === "src") {
      if (this.#source === null) this.load();
    } else if (name === "session-id") {
      if (isReplayLoader(this.source)) this.load();
      else this.#rebuild(true);
    } else if (name === "speed") {
      const rate = Number(value);
      if (rate > 0 && rate !== this.#rate) this.playbackRate = rate;
    } else if (name === "loop") {
      if (this.#clock) this.#clock.loop = value !== null;
    } else if (name === "hide-controls") {
      this.#ui?.frame.classList.toggle("nocontrols", value !== null);
      this.#resize();
    } else if (name === "tween-ms") {
      this.#draw();
    } else if (name === "assets") {
      this.#animations.clear();
      this.#animationSources.clear();
      this.#animationGeneration++;
      if (this.#timeline) this.#loadAnimations(this.#timeline);
      this.#draw();
    } else if (name === "map-tiles") {
      this.#tiles.clear();
      this.#draw();
    }
  }

  // Internals

  #ensureUi(): void {
    if (this.#ui) return;
    const root = this.shadowRoot ?? this.attachShadow({ mode: "open" });
    root.innerHTML = `<style>${STYLE}</style>
<div class="root" part="root">
  <div class="stage" part="stage"><slot name="beside"></slot><div class="view-stack"><canvas class="view" part="canvas" role="img" aria-label="Session replay"></canvas><div class="web-layers" part="web-layers"></div></div><div class="message" part="message"></div></div>
  <button class="big" part="big-play-button" type="button" aria-label="Play">${ICONS.play}</button>
  <div class="controls" part="controls">
    <div class="scrub" part="scrubber" role="slider" tabindex="0" aria-label="Seek" aria-valuemin="0" aria-valuemax="0" aria-valuenow="0" aria-valuetext="0:00 of 0:00">
      <div class="track"><div class="buffered"></div><div class="played"></div></div>
      <div class="markers" part="markers"></div>
      <div class="knob"></div>
      <div class="preview" part="preview" hidden><canvas></canvas><div class="preview-text"></div></div>
    </div>
    <div class="row">
      <button class="play" part="play-button" type="button" aria-label="Play">${ICONS.play}</button>
      <button class="back" part="skip-back-button" type="button" aria-label="Back ${SKIP_SECONDS} seconds" title="Back ${SKIP_SECONDS} s (←)">${ICONS.back}</button>
      <button class="forward" part="skip-forward-button" type="button" aria-label="Forward ${SKIP_SECONDS} seconds" title="Forward ${SKIP_SECONDS} s (→)">${ICONS.forward}</button>
      <span class="time" part="time">0:00 / 0:00</span>
      <span class="screen" part="screen"></span>
      <button class="marks" part="markers-button" type="button" aria-label="Markers" aria-pressed="true" title="Markers (M)">${ICONS.markers}</button>
      <div class="speedwrap">
        <button class="speed" part="speed" type="button" aria-haspopup="menu" aria-expanded="false" aria-label="Playback speed">1×</button>
        <div class="menu" part="speed-menu" role="menu" aria-label="Playback speed" hidden></div>
      </div>
      <button class="fs" part="fullscreen-button" type="button" aria-label="Full screen" title="Full screen (F)">${ICONS.fullscreen}</button>
    </div>
  </div>
</div>`;
    const $ = <T extends Element>(selector: string) => root.querySelector(selector) as T;
    this.#ui = {
      root,
      frame: $(".root"),
      stage: $(".stage"),
      beside: $("slot[name=beside]"),
      canvas: $("canvas.view"),
      webLayers: $(".web-layers"),
      message: $(".message"),
      big: $(".big"),
      controls: $(".controls"),
      scrub: $(".scrub"),
      buffered: $(".buffered"),
      played: $(".played"),
      knob: $(".knob"),
      markerLayer: $(".markers"),
      preview: $(".preview"),
      previewCanvas: $(".preview canvas"),
      previewText: $(".preview-text"),
      play: $(".play"),
      back: $(".back"),
      forward: $(".forward"),
      time: $(".time"),
      screen: $(".screen"),
      marks: $(".marks"),
      speed: $(".speed"),
      menu: $(".menu"),
      fullscreen: $(".fs"),
    };
    const ui = this.#ui;
    ui.frame.classList.toggle("nocontrols", this.hideControls);
    this.#syncSpeedSelect();
    this.#syncFullscreenButton();
    const toggle = () => (this.paused ? void this.play() : this.pause());
    ui.play.addEventListener("click", toggle);
    ui.big.addEventListener("click", toggle);
    ui.back.addEventListener("click", () => this.seek(this.currentTime - SKIP_SECONDS));
    ui.forward.addEventListener("click", () => this.seek(this.currentTime + SKIP_SECONDS));
    ui.marks.addEventListener("click", () => this.#toggleMarkers());
    ui.fullscreen.addEventListener("click", () => this.#toggleFullscreen());
    ui.speed.addEventListener("click", () => this.#openSpeedMenu(ui.menu.hidden));
    ui.menu.addEventListener("click", (event) => {
      const item = (event.target as Element).closest<HTMLElement>("[role=menuitemradio]");
      if (!item) return;
      this.playbackRate = Number(item.dataset.rate);
      this.#openSpeedMenu(false);
      ui.speed.focus();
    });
    ui.menu.addEventListener("keydown", (event) => {
      const items = [...ui.menu.querySelectorAll<HTMLElement>("[role=menuitemradio]")];
      const index = items.indexOf(root.activeElement as HTMLElement);
      if (event.key === "ArrowDown" || event.key === "ArrowUp") {
        event.preventDefault();
        event.stopPropagation();
        items[(index + (event.key === "ArrowDown" ? 1 : -1) + items.length) % items.length]?.focus();
      } else if (event.key === "Escape" || event.key === "Tab") {
        this.#openSpeedMenu(false);
        if (event.key === "Escape") {
          event.stopPropagation();
          ui.speed.focus();
        }
      }
    });

    ui.frame.addEventListener("pointermove", (event) => {
      if (event.pointerType !== "touch") this.#wakeControls();
    });
    ui.frame.addEventListener("pointerleave", () => {
      this.#pointerOverControls = false;
      if (!this.paused && !this.#scrubbing) this.#setIdle(true);
    });
    ui.controls.addEventListener("pointerenter", () => (this.#pointerOverControls = true));
    ui.controls.addEventListener("pointerleave", () => {
      this.#pointerOverControls = false;
      this.#wakeControls();
    });
    ui.controls.addEventListener("focusin", () => this.#wakeControls());
    ui.controls.addEventListener("focusout", () => this.#wakeControls());
    let menuClosedByPointer = false;
    ui.frame.addEventListener("pointerdown", (event) => {
      const path = event.composedPath();
      menuClosedByPointer = !ui.menu.hidden && !path.includes(ui.menu) && !path.includes(ui.speed);
      if (menuClosedByPointer) this.#openSpeedMenu(false);
    });
    ui.frame.addEventListener("click", (event) => {
      const path = event.composedPath();
      if (menuClosedByPointer || this.hideControls || path.includes(ui.controls) || path.includes(ui.big) || !this.#clock) return;
      if ((event as PointerEvent).pointerType === "touch") {
        if (this.#idle) this.#wakeControls();
        else if (!this.paused) this.#setIdle(true);
      } else {
        toggle();
        this.#wakeControls();
      }
    });

    const timeAtPointer = (event: PointerEvent) => {
      const box = ui.scrub.getBoundingClientRect();
      return Math.min(1, Math.max(0, (event.clientX - box.left) / (box.width || 1))) * (this.#clock ? this.#clock.durationMs / 1000 : 0);
    };
    ui.scrub.addEventListener("pointerdown", (event) => {
      if (!this.#clock || event.button > 0) return;
      this.#scrubbing = true;
      ui.scrub.classList.add("dragging");
      ui.scrub.setPointerCapture?.(event.pointerId);
      this.seek(timeAtPointer(event));
      this.#showPreview(timeAtPointer(event));
    });
    ui.scrub.addEventListener("pointermove", (event) => {
      if (this.#scrubbing) this.seek(timeAtPointer(event));
      if (this.#scrubbing || event.pointerType !== "touch") this.#showPreview(timeAtPointer(event));
    });
    const endScrub = () => {
      if (!this.#scrubbing) return;
      this.#scrubbing = false;
      ui.scrub.classList.remove("dragging");
      ui.preview.hidden = true;
      this.#wakeControls();
    };
    ui.scrub.addEventListener("pointerup", endScrub);
    ui.scrub.addEventListener("pointercancel", endScrub);
    ui.scrub.addEventListener("pointerleave", () => {
      if (!this.#scrubbing) ui.preview.hidden = true;
    });

    this.tabIndex = this.tabIndex < 0 && !this.hasAttribute("tabindex") ? 0 : this.tabIndex;
    this.addEventListener("keydown", (keyEvent: Event) => this.#handleKey(keyEvent as KeyboardEvent));
    ui.beside.addEventListener("slotchange", () => this.#resize());
    if (typeof ResizeObserver !== "undefined") {
      this.#resizeObserver = new ResizeObserver(() => this.#resize());
      this.#resizeObserver.observe(ui.stage);
    }
  }

  #handleKey(event: KeyboardEvent): void {
    if (event.ctrlKey || event.metaKey || event.altKey) return;
    const ui = this.#ui;
    const target = event.composedPath()[0];
    if (target instanceof HTMLInputElement || target instanceof HTMLSelectElement || target instanceof HTMLTextAreaElement) return;
    const onButton = target instanceof HTMLButtonElement;
    const key = event.key;
    if (!this.hideControls) this.#wakeControls();
    if (key === " " || key === "k" || key === "K") {
      if (onButton && key === " ") return;
      event.preventDefault();
      if (this.paused) void this.play();
      else this.pause();
    } else if (key === "ArrowRight" || key === "ArrowLeft") {
      event.preventDefault();
      this.seek(this.currentTime + (key === "ArrowRight" ? SKIP_SECONDS : -SKIP_SECONDS));
    } else if ((key === "Home" || key === "End") && target === ui?.scrub) {
      event.preventDefault();
      this.seek(key === "Home" ? 0 : this.duration);
    } else if (key === "f" || key === "F") {
      event.preventDefault();
      this.#toggleFullscreen();
    } else if (key === "m" || key === "M") {
      event.preventDefault();
      this.#toggleMarkers();
    } else if (key === "Escape" && ui && !ui.menu.hidden) {
      this.#openSpeedMenu(false);
      ui.speed.focus();
    }
  }

  #setIdle(idle: boolean): void {
    clearTimeout(this.#hideTimer);
    this.#idle = idle;
    this.#ui?.frame.classList.toggle("idle", idle);
    if (idle && this.#ui) {
      this.#ui.preview.hidden = true;
      this.#openSpeedMenu(false);
    }
  }

  #wakeControls(): void {
    if (this.#idle) this.#setIdle(false);
    clearTimeout(this.#hideTimer);
    if (typeof setTimeout === "undefined") return;
    this.#hideTimer = setTimeout(() => {
      const ui = this.#ui;
      if (!ui || this.paused || this.#scrubbing || this.#pointerOverControls || !ui.menu.hidden) return;
      const focused = ui.root.activeElement;
      if (focused && ui.controls.contains(focused) && focused.matches(":focus-visible")) return;
      this.#setIdle(true);
    }, HIDE_CONTROLS_AFTER_MS);
  }

  #toggleMarkers(): void {
    this.#showMarkers = !this.#showMarkers;
    this.#ui?.frame.classList.toggle("nomarks", !this.#showMarkers);
    this.#ui?.marks.setAttribute("aria-pressed", String(this.#showMarkers));
  }

  #fullscreenElement(): Element | null {
    const doc = document as FullscreenDocument;
    return doc.fullscreenElement ?? doc.webkitFullscreenElement ?? null;
  }

  #toggleFullscreen(): void {
    const doc = document as FullscreenDocument;
    if (this.#fullscreenElement() === this) {
      if (doc.exitFullscreen) void doc.exitFullscreen().catch(() => {});
      else doc.webkitExitFullscreen?.();
      return;
    }
    const element = this as unknown as FullscreenElement;
    if (element.requestFullscreen) void element.requestFullscreen().catch(() => {});
    else element.webkitRequestFullscreen?.();
  }

  #syncFullscreenButton(): void {
    const ui = this.#ui;
    if (!ui || typeof document === "undefined") return;
    const doc = document as FullscreenDocument;
    ui.fullscreen.hidden = !(doc.fullscreenEnabled || doc.webkitFullscreenEnabled);
    const full = this.#fullscreenElement() === this;
    ui.fullscreen.innerHTML = full ? ICONS.exitFullscreen : ICONS.fullscreen;
    ui.fullscreen.setAttribute("aria-label", full ? "Exit full screen" : "Full screen");
    this.#resize();
  }

  #openSpeedMenu(open: boolean): void {
    const ui = this.#ui;
    if (!ui || ui.menu.hidden === !open) return;
    ui.menu.hidden = !open;
    ui.speed.setAttribute("aria-expanded", String(open));
    if (open) ui.menu.querySelector<HTMLElement>("[aria-checked=true]")?.focus();
    else this.#wakeControls();
  }

  #renderMarkers(): void {
    const ui = this.#ui;
    const duration = this.#clock ? this.#clock.durationMs / 1000 : 0;
    if (!ui) return;
    ui.markerLayer.replaceChildren(
      ...this.#markers.map((marker) => {
        const dot = document.createElement("div");
        dot.className = `marker ${marker.kind}`;
        dot.setAttribute("part", `marker marker-${marker.kind}`);
        dot.style.left = `${duration > 0 ? (marker.time / duration) * 100 : 0}%`;
        return dot;
      }),
    );
  }

  #showPreview(seconds: number): void {
    const ui = this.#ui;
    const timeline = this.#timeline;
    const clock = this.#clock;
    if (!ui || !timeline || !clock) return;
    const duration = clock.durationMs / 1000;
    const box = ui.scrub.getBoundingClientRect();
    const near = this.#showMarkers && box.width ? this.#markers.find((m) => Math.abs(((m.time - seconds) / duration) * box.width) <= 6) : undefined;
    const time = near?.time ?? seconds;
    const timeMs = clock.startMs + time * 1000;
    const { width: vw, height: vh } = timeline.frames[0]!.viewport;
    const height = Math.min(160, Math.max(80, ui.frame.getBoundingClientRect().height * 0.3));
    const width = Math.round((height * vw) / vh);
    const dpr = Math.min(2, globalThis.devicePixelRatio || 1);
    const canvas = ui.previewCanvas;
    canvas.style.width = `${width}px`;
    canvas.style.height = `${Math.round(height)}px`;
    if (canvas.width !== Math.round(width * dpr)) canvas.width = Math.round(width * dpr);
    if (canvas.height !== Math.round(height * dpr)) canvas.height = Math.round(height * dpr);
    const state = playbackStateAt(timeline, timeMs, { maxTweenMs: this.tweenMs });
    const label = near ? (near.kind === "navigation" ? `→ ${near.label}` : near.label) : (state?.screen ?? "");
    ui.previewText.textContent = label ? `${formatTime(time)} · ${label}` : formatTime(time);
    ui.preview.hidden = false;
    const half = Math.max(width, ui.preview.getBoundingClientRect().width) / 2;
    const x = Math.min(Math.max((time / duration) * box.width, half - 8), box.width - half + 8);
    ui.preview.style.left = `${x - half}px`;
    ui.preview.style.width = `${half * 2}px`;
    cancelAnimationFrame(this.#previewRequest);
    this.#previewRequest = requestAnimationFrame(() => {
      const ctx = canvas.getContext("2d");
      if (!ctx) return;
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.clearRect(0, 0, canvas.width, canvas.height);
      (this.#renderer ?? renderAt)(ctx, timeline, timeMs, { scale: canvas.width / vw, images: this.#loadedImages(), mapTiles: this.#mapTiles(), tweenMs: this.tweenMs, touches: false,
        animations: this.#animations });
    });
  }

  #reset(): void {
    cancelAnimationFrame(this.#frameRequest);
    this.#frameRequest = 0;
    this.#records = [];
    this.#sessions = [];
    this.#timeline = null;
    this.#clock = null;
    this.#images.clear();
    this.#animations.clear();
    this.#animationSources.clear();
    this.#animationGeneration++;
    this.#webOverlay?.clear();
    this.#lastScreen = undefined;
    this.#lastTimeUpdate = -Infinity;
    this.#markers = [];
    this.#renderMarkers();
    this.#syncPlayButton();
  }

  #append(records: ReplayRecord[]): void {
    const first = !this.#timeline;
    this.#records = this.#records.concat(records);
    this.#sessions = listSessions(this.#records);
    this.#rebuild(false);
    if (!this.#timeline) return;
    this.#emit(first ? "loadedmetadata" : "progress");
    if (first && this.#autoplayPending) {
      this.#autoplayPending = false;
      void this.play();
    }
  }

  #rebuild(sessionChanged: boolean): void {
    if (!this.#records.length) return;
    const wanted = this.getAttribute("session-id") ?? this.#timeline?.sessionId ?? this.#sessions[0]?.id;
    const timeline = buildTimeline(this.#records, wanted);
    if (!timeline.frames.length) {
      this.#showMessage(wanted ? `No frames for session ${wanted}` : "No session replay records found");
      return;
    }
    const previous = this.#clock;
    const keepTime = previous && !sessionChanged ? previous.time() : timeline.startMs;
    const wasPlaying = !!previous?.playing && !sessionChanged;
    this.#timeline = timeline;
    this.#clock = new PlaybackClock({ startMs: timeline.startMs, endMs: timeline.endMs, loop: this.loop });
    this.#clock.playbackRate = this.#rate;
    this.#clock.seek(keepTime);
    if (wasPlaying) this.#clock.play();
    for (const resource of timeline.resources.values()) {
      if (this.#images.has(resource.id) || typeof Image === "undefined") continue;
      const image = new Image();
      image.onload = () => this.#draw();
      image.src = `data:${resource.mimeType};base64,${resource.data}`;
      this.#images.set(resource.id, image);
    }
    this.#loadAnimations(timeline);
    this.#showMessage(null);
    this.#markers = replayMarkers(timeline);
    this.#renderMarkers();
    this.#ui?.scrub.setAttribute("aria-valuemax", (this.#clock.durationMs / 1000).toFixed(1));
    this.#resize();
    if (sessionChanged) this.#lastScreen = undefined;
  }

  /**
   * Fetches each animated image the timeline links, once, with CORS and no credentials, and decodes it into the
   * element's own canvases so the replay canvas stays readable. An image that fails keeps its recorded frame.
   */
  #loadAnimations(timeline: Timeline): void {
    if (typeof document === "undefined" || typeof fetch === "undefined") return;
    const template = this.assets ?? undefined;
    const generation = this.#animationGeneration;
    for (const asset of timelineAssets(timeline)) {
      const key = animationKey(asset)!;
      if (this.#animationSources.has(key)) continue;
      this.#animationSources.set(key, { key, origin: "loading" });
      void loadAnimation(asset, fetchAnimationBytes, makeCanvasFrame, template).then((loaded) => {
        if (generation !== this.#animationGeneration) return;
        if (!loaded) {
          this.#animationSources.set(key, { key, origin: "recorded" });
          return;
        }
        this.#animations.set(key, loaded.animation);
        this.#animationSources.set(key, { key, origin: loaded.origin, url: loaded.url });
        this.#draw();
      });
    }
  }

  #resize(): void {
    const ui = this.#ui;
    const timeline = this.#timeline;
    if (!ui || !timeline) return;
    const frame = timeline.frames[0]!;
    const { width: vw, height: vh } = frame.viewport;
    const box = ui.stage.getBoundingClientRect();
    if (!box.width || !box.height || !vw || !vh) return;
    const width = ui.beside.assignedElements().length ? (box.width - (parseFloat(getComputedStyle(ui.stage).columnGap) || 0)) / 2 : box.width;
    this.#fitScale = Math.min(width / vw, box.height / vh);
    this.#dpr = Math.min(3, globalThis.devicePixelRatio || 1);
    const cssW = Math.floor(vw * this.#fitScale);
    const cssH = Math.floor(vh * this.#fitScale);
    ui.canvas.style.width = `${cssW}px`;
    ui.canvas.style.height = `${cssH}px`;
    ui.stage.style.setProperty("--otel-replay-view-height", `${cssH}px`);
    ui.canvas.width = Math.round(cssW * this.#dpr);
    ui.canvas.height = Math.round(cssH * this.#dpr);
    for (const upper of this.#upperCanvases) {
      upper.width = ui.canvas.width;
      upper.height = ui.canvas.height;
    }
    this.#draw();
  }

  #handleVisibility(): void {
    if (this.#media) return;
    if (document.visibilityState === "hidden") {
      if (this.#clock?.playing) {
        this.pause();
        this.#pausedByVisibility = true;
      }
    } else if (this.#pausedByVisibility) {
      this.#pausedByVisibility = false;
      void this.play();
    }
  }

  #startLoop(): void {
    if (this.#frameRequest || typeof requestAnimationFrame === "undefined") return;
    const step = () => {
      this.#frameRequest = 0;
      this.#draw();
      if (this.#media ? !this.#media.paused : this.#clock?.playing) this.#frameRequest = requestAnimationFrame(step);
      else if (this.#clock?.ended) {
        this.#syncPlayButton();
        this.#emit("ended");
      }
    };
    this.#frameRequest = requestAnimationFrame(step);
  }

  #mediaSessionMs(mediaSeconds: number): number {
    return this.#mediaStartMs + mediaSeconds * 1000;
  }

  #draw(sessionMs?: number): void {
    const ui = this.#ui;
    const timeline = this.#timeline;
    const clock = this.#clock;
    if (!ui || !timeline || !clock) return;
    if (this.#media) clock.seek(sessionMs ?? this.#mediaSessionMs(this.#media.currentTime));
    const now = clock.time();
    const playing = !this.paused;
    const ctx = ui.canvas.getContext("2d");
    let state: PlaybackState | null;
    if (ctx && ui.canvas.width) {
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.clearRect(0, 0, ui.canvas.width, ui.canvas.height);
      const options = { scale: this.#fitScale * this.#dpr, images: this.#loadedImages(), mapTiles: this.#mapTiles(), tweenMs: this.tweenMs, animations: this.#animations };
      const layered = this.#renderer ? null : this.#drawWebViews(ctx, timeline, now, options, playing);
      if (layered !== null) state = layered;
      else if (this.#renderer) {
        this.#renderer(ctx, timeline, now, options);
        state = playbackStateAt(timeline, now, { maxTweenMs: this.tweenMs });
      } else state = renderAt(ctx, timeline, now, options);
    } else state = playbackStateAt(timeline, now, { maxTweenMs: this.tweenMs });
    if (!state) return;
    const current = (now - clock.startMs) / 1000;
    const duration = clock.durationMs / 1000;
    const fraction = duration > 0 ? Math.min(1, Math.max(0, current / duration)) : 0;
    ui.played.style.width = `${fraction * 100}%`;
    ui.knob.style.left = `${fraction * 100}%`;
    ui.buffered.style.width = `${this.#bufferedFraction() * 100}%`;
    ui.scrub.setAttribute("aria-valuenow", current.toFixed(1));
    ui.scrub.setAttribute("aria-valuetext", `${formatTime(current)} of ${formatTime(duration)}`);
    ui.time.textContent = `${formatTime(current)} / ${formatTime(duration)}`;
    ui.screen.textContent = state.screen ?? "";
    ui.screen.title = state.screen ?? "";
    ui.canvas.setAttribute("aria-label", state.screen ? `Session replay: ${state.screen}` : "Session replay");
    if (state.screen !== this.#lastScreen) {
      const firstScreen = this.#lastScreen === undefined;
      this.#lastScreen = state.screen;
      if (!firstScreen || !playing) this.#emit("screenchange");
    }
    const wall = performance.now();
    if (wall - this.#lastTimeUpdate >= 250 || !playing) {
      this.#lastTimeUpdate = wall;
      this.#emit("timeupdate");
    }
  }

  /**
   * Draws a frame with recorded web view pages in it: the wireframes up to each web view's placeholder on the canvas
   * below it, the page over it, and the rest on a canvas above, so native views drawn after a web view stay on top.
   * Returns the state drawn, or `null` when no recorded page is on screen and the plain path should draw.
   */
  #drawWebViews(
    ctx: CanvasRenderingContext2D,
    timeline: Timeline,
    now: number,
    options: { scale: number; images: ReadonlyMap<string, CanvasImageSource>; tweenMs: number; animations: ReadonlyMap<string, Animation> },
    playing: boolean,
  ): PlaybackState | null {
    const ui = this.#ui!;
    if (!timeline.webViews?.size) {
      this.#hideWebViews();
      return null;
    }
    if (!this.#webOverlay) {
      this.#loadWebOverlay();
      return null;
    }
    const state = playbackStateAt(timeline, now, { maxTweenMs: options.tweenMs });
    const layers = state ? webViewLayers(timeline, state.wireframes, now) : [];
    if (!state || !layers.length) {
      this.#hideWebViews();
      return null;
    }
    const touches = touchesNear(timeline, now, DEFAULT_TOUCH_MS);
    const draw = (target: CanvasRenderingContext2D, from: number, to: number) =>
      renderState(target, state, { scale: options.scale, images: options.images, range: [from, to], touches, nowMs: now,
                                    animations: options.animations });
    draw(ctx, 0, layers[0]!.index + 1);
    while (this.#upperCanvases.length < layers.length) {
      const upper = document.createElement("canvas");
      upper.width = ui.canvas.width;
      upper.height = ui.canvas.height;
      ui.webLayers.append(upper);
      this.#upperCanvases.push(upper);
    }
    this.#upperCanvases.forEach((upper, i) => {
      upper.hidden = i >= layers.length;
      if (upper.hidden) return;
      upper.style.zIndex = String(2 * i + 2);
      const upperCtx = upper.getContext("2d");
      if (!upperCtx) return;
      upperCtx.setTransform(1, 0, 0, 1, 0, 0);
      upperCtx.clearRect(0, 0, upper.width, upper.height);
      draw(upperCtx, layers[i]!.index + 1, layers[i + 1] ? layers[i + 1]!.index + 1 : state.wireframes.length);
    });
    this.#webOverlay.render({ timeMs: now, scale: this.#fitScale, layers, playing, speed: this.#rate, zIndex: (i) => 2 * i + 1, assets: this.getAttribute("assets") ?? undefined });
    return state;
  }

  #hideWebViews(): void {
    for (const upper of this.#upperCanvases) upper.hidden = true;
    this.#webOverlay?.render({ timeMs: 0, scale: this.#fitScale, layers: [], playing: false, speed: this.#rate });
  }

  #loadWebOverlay(): void {
    if (this.#webOverlayLoading || typeof document === "undefined") return;
    this.#webOverlayLoading = true;
    import("@otel-session-replay/web").then(
      ({ WebViewOverlay }) => {
        if (!this.#ui) return;
        this.#webOverlay = new WebViewOverlay(this.#ui.webLayers);
        this.#draw();
      },
      (error: unknown) => this.dispatchEvent(new CustomEvent<ReplayErrorDetail>("error", { detail: { error: error instanceof Error ? error : new Error(String(error)) } })),
    );
  }

  #bufferedFraction(): number {
    const clock = this.#clock;
    const media = this.#media;
    if (!clock || !(clock.durationMs > 0)) return 0;
    if (!media) return 1;
    const ranges = media.buffered;
    if (!ranges?.length) return 0;
    return Math.min(1, Math.max(0, (this.#mediaSessionMs(ranges.end(ranges.length - 1)) - clock.startMs) / clock.durationMs));
  }

  /**
   * Raster tiles from the `map-tiles` URL template for maps whose camera was recorded, loaded as they are first
   * needed. Without the attribute no tile is fetched, so a replay never reveals where its map looked to a tile server.
   */
  #mapTiles(): MapTileSource | undefined {
    const template = this.getAttribute("map-tiles");
    if (!template || typeof Image === "undefined") return undefined;
    return {
      tile: (z, x, y) => {
        const key = `${z}/${x}/${y}`;
        let image = this.#tiles.get(key);
        if (!image) {
          image = new Image();
          image.crossOrigin = "anonymous";
          image.onload = () => this.#draw();
          image.src = tileUrl(template, { z, x, y });
          this.#tiles.set(key, image);
        }
        return image.complete && image.naturalWidth ? image : undefined;
      },
    };
  }

  #loadedImages(): Map<string, CanvasImageSource> {
    const out = new Map<string, CanvasImageSource>();
    for (const [id, image] of this.#images) if (image.complete && image.naturalWidth) out.set(id, image);
    return out;
  }

  #detail(): ReplayEventDetail {
    return {
      currentTime: this.currentTime,
      duration: this.duration,
      screen: this.#lastScreen ?? null,
      sessionId: this.#timeline?.sessionId ?? null,
    };
  }

  #emit(type: Exclude<keyof OtelSessionReplayEventMap, "error">): void {
    this.dispatchEvent(new CustomEvent<ReplayEventDetail>(type, { detail: this.#detail() }));
  }

  #showMessage(text: string | null): void {
    if (!this.#ui) return;
    this.#ui.message.hidden = text === null;
    this.#ui.message.textContent = text ?? "";
  }

  #syncPlayButton(): void {
    const ui = this.#ui;
    if (!ui) return;
    const playing = !!this.#clock && !this.paused;
    for (const button of [ui.play, ui.big]) {
      button.innerHTML = playing ? ICONS.pause : ICONS.play;
      button.setAttribute("aria-label", playing ? "Pause" : "Play");
      button.title = playing ? "Pause (K)" : "Play (K)";
    }
    if (playing) this.#wakeControls();
    else this.#setIdle(false);
  }

  #syncSpeedSelect(): void {
    const ui = this.#ui;
    if (!ui) return;
    const rates = SPEEDS.includes(this.#rate) ? SPEEDS : [...SPEEDS, this.#rate].sort((a, b) => a - b);
    ui.menu.innerHTML =
      `<div class="menu-title">Speed</div>` +
      rates
        .map((r) => `<button type="button" role="menuitemradio" data-rate="${r}" aria-checked="${r === this.#rate}" tabindex="-1">${r === 1 ? "Normal" : `${r}×`}</button>`)
        .join("");
    ui.speed.textContent = `${this.#rate}×`;
    ui.speed.setAttribute("aria-label", `Playback speed, ${this.#rate}×`);
  }
}

/** Registers `<otel-session-replay>` once; a no-op outside a browser, so SSR can import it. */
export function defineOtelSessionReplay(tagName: string = TAG_NAME): void {
  if (typeof customElements === "undefined" || customElements.get(tagName)) return;
  customElements.define(tagName, tagName === TAG_NAME ? OtelSessionReplayElement : class extends OtelSessionReplayElement {});
}

declare global {
  interface HTMLElementTagNameMap {
    "otel-session-replay": OtelSessionReplayElement;
  }
}

async function fetchAnimationBytes(url: string): Promise<Uint8Array> {
  const response = await fetch(url, { mode: "cors", credentials: "omit", signal: AbortSignal.timeout(15_000) });
  if (!response.ok) throw new Error(`${response.status} ${url}`);
  const bytes = new Uint8Array(await response.arrayBuffer());
  if (bytes.length > MAX_ANIMATION_BYTES) throw new Error(`${url} is over ${MAX_ANIMATION_BYTES} bytes`);
  return bytes;
}

function makeCanvasFrame(rgba: Uint8ClampedArray, width: number, height: number): CanvasImageSource {
  const canvas = document.createElement("canvas");
  canvas.width = width;
  canvas.height = height;
  canvas.getContext("2d")!.putImageData(new ImageData(new Uint8ClampedArray(rgba), width, height), 0, 0);
  return canvas;
}
