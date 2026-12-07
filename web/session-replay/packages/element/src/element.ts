import {
  DEFAULT_MAX_TWEEN_MS,
  PlaybackClock,
  buildTimeline,
  isReplayLoader,
  listSessions,
  playbackStateAt,
  readReplaySource,
  type PlaybackState,
  type ReplayRecord,
  type ReplaySource,
  type SessionSummary,
  type Timeline,
} from "@otel-session-replay/core";
import { renderAt } from "@otel-session-replay/core/render";

export const TAG_NAME = "otel-session-replay";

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

const STYLE = `
:host { display: block; position: relative; height: 600px; color: #1b1b1b; font: 13px/1.3 system-ui, -apple-system, "Segoe UI", sans-serif;
  --otel-replay-accent: #0072B2; --otel-replay-device-radius: 28px; --otel-replay-device-border: #d0d0d7; }
:host([hidden]) { display: none; }
.root { display: flex; flex-direction: column; height: 100%; gap: 8px; }
.stage { position: relative; flex: 1 1 auto; min-height: 0; display: grid; place-items: center; }
canvas { display: block; border-radius: var(--otel-replay-device-radius); box-shadow: 0 0 0 1px var(--otel-replay-device-border); background: #fff; }
.message { position: absolute; inset: 0; display: grid; place-items: center; color: #6e6e73; text-align: center; padding: 16px; }
.message[hidden] { display: none; }
.controls { display: flex; align-items: center; gap: 8px; flex: 0 0 auto; }
.controls[hidden] { display: none; }
button, select { font: inherit; color: inherit; background: #f2f2f5; border: 1px solid #d0d0d7; border-radius: 6px; padding: 3px 8px; cursor: pointer; }
button:focus-visible, select:focus-visible, input:focus-visible { outline: 2px solid var(--otel-replay-accent); outline-offset: 1px; }
button.play { width: 64px; }
input[type=range] { flex: 1 1 auto; min-width: 60px; accent-color: var(--otel-replay-accent); }
.time { font-variant-numeric: tabular-nums; white-space: nowrap; }
.screen { color: #6e6e73; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; max-width: 30%; }
@media (prefers-color-scheme: dark) {
  :host { color: #e8e8ed; --otel-replay-device-border: #3a3a40; }
  button, select { background: #2a2a30; border-color: #3a3a40; }
}
`;

const SPEEDS = [0.5, 1, 2, 4, 8];

const HTMLElementBase: typeof HTMLElement =
  typeof HTMLElement === "undefined" ? (class {} as unknown as typeof HTMLElement) : HTMLElement;

function formatTime(seconds: number): string {
  const s = Math.max(0, seconds);
  return `${Math.floor(s / 60)}:${Math.floor(s % 60).toString().padStart(2, "0")}`;
}

/**
 * `<otel-session-replay>` plays one session of OpenTelemetry session replay records on a canvas, tweening
 * wireframes between captured frames at the display's refresh rate.
 */
export class OtelSessionReplayElement extends HTMLElementBase {
  static readonly observedAttributes = ["src", "session-id", "speed", "loop", "hide-controls", "tween-ms"];

  #source: ReplaySource | null = null;
  #records: ReplayRecord[] = [];
  #sessions: SessionSummary[] = [];
  #timeline: Timeline | null = null;
  #clock: PlaybackClock | null = null;
  #rate = 1;
  #images = new Map<string, HTMLImageElement>();
  #abort: AbortController | null = null;
  #frameRequest = 0;
  #lastTimeUpdate = -Infinity;
  #lastScreen: string | null | undefined = undefined;
  #pausedByVisibility = false;
  #autoplayPending = false;
  #scrubbing = false;
  #fitScale = 1;
  #dpr = 1;
  #ui: {
    root: ShadowRoot;
    stage: HTMLDivElement;
    canvas: HTMLCanvasElement;
    message: HTMLDivElement;
    controls: HTMLDivElement;
    play: HTMLButtonElement;
    scrub: HTMLInputElement;
    time: HTMLSpanElement;
    speed: HTMLSelectElement;
    screen: HTMLSpanElement;
  } | null = null;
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
    const speed = Number(this.getAttribute("speed"));
    if (speed > 0) this.playbackRate = speed;
    if (!this.#timeline) this.load();
    else this.#draw();
  }

  disconnectedCallback(): void {
    document.removeEventListener("visibilitychange", this.#onVisibility);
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
      if (this.#ui) this.#ui.controls.hidden = value !== null;
      this.#resize();
    } else if (name === "tween-ms") {
      this.#draw();
    }
  }

  // Internals

  #ensureUi(): void {
    if (this.#ui) return;
    const root = this.shadowRoot ?? this.attachShadow({ mode: "open" });
    root.innerHTML = `<style>${STYLE}</style>
<div class="root" part="root">
  <div class="stage" part="stage"><canvas part="canvas" role="img" aria-label="Session replay"></canvas><div class="message" part="message"></div></div>
  <div class="controls" part="controls">
    <button class="play" part="play-button" type="button" aria-label="Play">Play</button>
    <span class="time" part="time">0:00 / 0:00</span>
    <input class="scrub" part="scrubber" type="range" min="0" max="0" step="0.01" value="0" aria-label="Seek">
    <select class="speed" part="speed" aria-label="Playback speed">${SPEEDS.map((s) => `<option value="${s}">${s}×</option>`).join("")}</select>
    <span class="screen" part="screen"></span>
  </div>
</div>`;
    const $ = <T extends Element>(selector: string) => root.querySelector(selector) as T;
    this.#ui = {
      root,
      stage: $(".stage"),
      canvas: $("canvas"),
      message: $(".message"),
      controls: $(".controls"),
      play: $(".play"),
      scrub: $(".scrub"),
      time: $(".time"),
      speed: $(".speed"),
      screen: $(".screen"),
    };
    const ui = this.#ui;
    ui.controls.hidden = this.hideControls;
    this.#syncSpeedSelect();
    ui.play.addEventListener("click", () => (this.paused ? void this.play() : this.pause()));
    ui.scrub.addEventListener("pointerdown", () => (this.#scrubbing = true));
    ui.scrub.addEventListener("pointerup", () => (this.#scrubbing = false));
    ui.scrub.addEventListener("input", () => this.seek(Number(ui.scrub.value)));
    ui.speed.addEventListener("change", () => (this.playbackRate = Number(ui.speed.value)));
    this.tabIndex = this.tabIndex < 0 && !this.hasAttribute("tabindex") ? 0 : this.tabIndex;
    this.addEventListener("keydown", (keyEvent: Event) => {
      const event = keyEvent as KeyboardEvent;
      const target = event.composedPath()[0];
      if (target instanceof HTMLInputElement || target instanceof HTMLSelectElement || target instanceof HTMLButtonElement) return;
      if (event.key === " " || event.key === "k") {
        event.preventDefault();
        if (this.paused) void this.play();
        else this.pause();
      } else if (event.key === "ArrowRight" || event.key === "ArrowLeft") {
        event.preventDefault();
        this.seek(this.currentTime + (event.key === "ArrowRight" ? 5 : -5));
      }
    });
    if (typeof ResizeObserver !== "undefined") {
      this.#resizeObserver = new ResizeObserver(() => this.#resize());
      this.#resizeObserver.observe(ui.stage);
    }
  }

  #reset(): void {
    cancelAnimationFrame(this.#frameRequest);
    this.#frameRequest = 0;
    this.#records = [];
    this.#sessions = [];
    this.#timeline = null;
    this.#clock = null;
    this.#images.clear();
    this.#lastScreen = undefined;
    this.#lastTimeUpdate = -Infinity;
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
    this.#showMessage(null);
    if (this.#ui) {
      this.#ui.scrub.max = String(this.#clock.durationMs / 1000);
    }
    this.#resize();
    if (sessionChanged) this.#lastScreen = undefined;
  }

  #resize(): void {
    const ui = this.#ui;
    const timeline = this.#timeline;
    if (!ui || !timeline) return;
    const frame = timeline.frames[0]!;
    const { width: vw, height: vh } = frame.viewport;
    const box = ui.stage.getBoundingClientRect();
    if (!box.width || !box.height || !vw || !vh) return;
    this.#fitScale = Math.min(box.width / vw, box.height / vh);
    this.#dpr = Math.min(3, globalThis.devicePixelRatio || 1);
    const cssW = Math.floor(vw * this.#fitScale);
    const cssH = Math.floor(vh * this.#fitScale);
    ui.canvas.style.width = `${cssW}px`;
    ui.canvas.style.height = `${cssH}px`;
    ui.canvas.width = Math.round(cssW * this.#dpr);
    ui.canvas.height = Math.round(cssH * this.#dpr);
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
      state = renderAt(ctx, timeline, now, { scale: this.#fitScale * this.#dpr, images: this.#loadedImages(), tweenMs: this.tweenMs });
    } else state = playbackStateAt(timeline, now, { maxTweenMs: this.tweenMs });
    if (!state) return;
    const current = (now - clock.startMs) / 1000;
    const duration = clock.durationMs / 1000;
    if (!this.#scrubbing) ui.scrub.value = String(current);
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
    if (!this.#ui) return;
    const playing = !!this.#clock && !this.paused;
    this.#ui.play.textContent = playing ? "Pause" : "Play";
    this.#ui.play.setAttribute("aria-label", playing ? "Pause" : "Play");
  }

  #syncSpeedSelect(): void {
    const select = this.#ui?.speed;
    if (!select) return;
    if (![...select.options].some((o) => Number(o.value) === this.#rate)) {
      const option = document.createElement("option");
      option.value = String(this.#rate);
      option.textContent = `${this.#rate}×`;
      select.append(option);
    }
    select.value = String(this.#rate);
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
