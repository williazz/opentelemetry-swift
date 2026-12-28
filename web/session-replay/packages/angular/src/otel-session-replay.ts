import {
  Directive,
  ElementRef,
  afterNextRender,
  booleanAttribute,
  effect,
  inject,
  input,
  model,
  numberAttribute,
  signal,
  untracked,
} from "@angular/core";
import {
  defineOtelSessionReplay,
  type OtelSessionReplayElement,
  type ReplayEventDetail,
  type ReplaySource,
} from "@otel-session-replay/element";

function optionalNumberAttribute(value: unknown): number | null {
  return value == null ? null : numberAttribute(value);
}

/**
 * Binds Angular inputs and signals to an `<otel-session-replay>` element. The element's own events
 * (`timeupdate`, `screenchange`, ...) bind with Angular's event syntax, and every other attribute, class and
 * style written on the element stays on it.
 */
@Directive({
  selector: "otel-session-replay",
  exportAs: "otelSessionReplay",
  host: {
    "[attr.session-id]": "sessionId()",
    "[attr.autoplay]": "autoplay() ? '' : null",
    "[attr.loop]": "loop() ? '' : null",
    "[attr.hide-controls]": "hideControls() ? '' : null",
    "[attr.speed]": "speed()",
    "[attr.tween-ms]": "tweenMs()",
    "(loadedmetadata)": "sync($event)",
    "(timeupdate)": "sync($event)",
    "(screenchange)": "sync($event)",
    "(play)": "sync($event)",
    "(pause)": "sync($event)",
    "(ended)": "sync($event)",
    "(progress)": "sync($event)",
  },
})
export class OtelSessionReplay {
  /** What to play: a URL, `File`, `Blob`, bytes, records, a session file object or a `ReplayLoader`. */
  readonly source = input<ReplaySource | null>(null);
  readonly sessionId = input<string | null>(null);
  readonly autoplay = input(false, { transform: booleanAttribute });
  readonly loop = input(false, { transform: booleanAttribute });
  readonly speed = input(1, { transform: numberAttribute });
  readonly hideControls = input(false, { transform: booleanAttribute });
  readonly tweenMs = input<number | null, unknown>(null, { transform: optionalNumberAttribute });

  /** Seconds since the session's first frame. Writing it seeks. */
  readonly currentTime = model(0);

  readonly #screen = signal<string | null>(null);
  /** The screen shown, as of the latest event. */
  readonly screen = this.#screen.asReadonly();

  readonly #host: ElementRef<OtelSessionReplayElement> = inject(ElementRef);
  readonly #defined = signal(false);
  #reportedTime = 0;

  constructor() {
    afterNextRender(() => {
      defineOtelSessionReplay();
      customElements.upgrade(this.#host.nativeElement);
      this.#defined.set(true);
    });
    effect(() => {
      const source = this.source();
      if (this.#defined()) untracked(() => (this.element.source = source));
    });
    effect(() => {
      const seconds = this.currentTime();
      if (this.#defined() && seconds !== this.#reportedTime) untracked(() => this.element.seek(seconds));
    });
  }

  /** The `<otel-session-replay>` element. */
  get element(): OtelSessionReplayElement {
    return this.#host.nativeElement;
  }

  play(): Promise<void> {
    return this.#defined() ? this.element.play() : Promise.resolve();
  }

  pause(): void {
    if (this.#defined()) this.element.pause();
  }

  seek(seconds: number): void {
    if (this.#defined()) this.element.seek(seconds);
  }

  protected sync(event: Event): void {
    const { currentTime, screen } = (event as CustomEvent<ReplayEventDetail>).detail;
    this.#reportedTime = currentTime;
    this.currentTime.set(currentTime);
    this.#screen.set(screen);
  }
}
