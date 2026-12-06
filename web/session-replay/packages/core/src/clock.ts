export interface PlaybackClockOptions {
  /** Epoch milliseconds of the first frame. */
  startMs: number;
  /** Epoch milliseconds of the last frame or touch. */
  endMs: number;
  /** A monotonic clock in milliseconds. Default `performance.now`. */
  now?: () => number;
  /** Start again from the beginning on reaching the end. Default `false`. */
  loop?: boolean;
}

/**
 * A media clock over session time. It holds no timers: call `time()` from an animation frame to read where
 * playback is, so a hidden tab, a paused element or a test with a fake `now` all advance it the same way.
 */
export class PlaybackClock {
  startMs: number;
  endMs: number;
  loop: boolean;
  private readonly now: () => number;
  private anchorWall = 0;
  private anchorMedia: number;
  private rate = 1;
  private running = false;
  private finished = false;

  constructor(options: PlaybackClockOptions) {
    this.startMs = options.startMs;
    this.endMs = options.endMs;
    this.loop = options.loop ?? false;
    this.now = options.now ?? (() => performance.now());
    this.anchorMedia = options.startMs;
  }

  get playing(): boolean {
    this.time();
    return this.running;
  }

  /** `true` once playback has reached the end without looping, until the next `play()` or `seek()`. */
  get ended(): boolean {
    this.time();
    return this.finished;
  }

  get playbackRate(): number {
    return this.rate;
  }

  set playbackRate(rate: number) {
    if (!(rate > 0) || !Number.isFinite(rate)) throw new RangeError(`playbackRate must be a positive number, got ${rate}`);
    this.anchorMedia = this.time();
    this.anchorWall = this.now();
    this.rate = rate;
  }

  get durationMs(): number {
    return Math.max(0, this.endMs - this.startMs);
  }

  /** The current session time in epoch milliseconds. */
  time(): number {
    if (!this.running) return this.anchorMedia;
    const t = this.anchorMedia + (this.now() - this.anchorWall) * this.rate;
    if (t < this.endMs) return t;
    if (this.loop && this.durationMs > 0) {
      const wrapped = this.startMs + ((t - this.startMs) % this.durationMs);
      this.anchorMedia = wrapped;
      this.anchorWall = this.now();
      return wrapped;
    }
    this.running = false;
    this.finished = true;
    this.anchorMedia = this.endMs;
    return this.endMs;
  }

  play(): void {
    if (this.running) return;
    if (this.finished || this.anchorMedia >= this.endMs) this.anchorMedia = this.startMs;
    this.finished = false;
    this.anchorWall = this.now();
    this.running = true;
  }

  pause(): void {
    if (!this.running) return;
    this.anchorMedia = this.time();
    this.running = false;
  }

  /** Moves to `timeMs`, in epoch milliseconds, clamped to the session. */
  seek(timeMs: number): void {
    this.anchorMedia = Math.min(this.endMs, Math.max(this.startMs, timeMs));
    this.anchorWall = this.now();
    this.finished = false;
  }
}
