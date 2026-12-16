# OtelSessionReplay (Angular)

**Experimental**

**`OtelSessionReplay`** is the standalone Angular directive of `@otel-session-replay/angular`. It attaches to the [`<otel-session-replay>`](../element/src/element.ts) custom element, binds signal inputs to it and exposes its time and screen as signals.

```mermaid
flowchart LR
  app["Angular component"] -- "inputs" --> wrapper["OtelSessionReplay directive"]
  wrapper -- ".source property,<br>attributes" --> element["#60;otel-session-replay#62;"]
  source[("ReplaySource<br>URL · Blob · records ·<br>ReplayLoader pages")] -- "records" --> element
  element -- "frames" --> canvas["canvas<br>(shadow DOM)"]
  element -. "(timeupdate), (screenchange), (play), (pause), (ended), (progress), (loadedmetadata), (error)" .-> wrapper
  wrapper -. "currentTime, screen" .-> app
  classDef input fill:#fff2cc,stroke:#000,color:#b45f06
  classDef viewer fill:#cfe2f3,stroke:#000,color:#b45f06
  classDef output fill:#f4cccc,stroke:#000,color:#b45f06
  class app,source input
  class wrapper,element viewer
  class canvas output
```

Pale yellow: data the app owns. Pale blue: the directive and the element it sits on. Pale pink: what the user sees. Solid arrows carry data down; dotted arrows carry events and state back up.

## Properties

Signal inputs, bound on the element.

- `source` Optional
  - : A `ReplaySource`: a URL string or `URL`, a `File` or `Blob`, an `ArrayBuffer` or view, an array of replay records, a session file object, or an async `ReplayLoader` that returns pages. Set as the element's `source` property, so non-string values work. Bind it as `[source]`. Default `null`.
- `sessionId` Optional
  - : A `string`: the `session.id` to play when the source holds several. Default: the earliest session.
- `autoplay`, `loop`, `hideControls` Optional
  - : `boolean` inputs with `booleanAttribute`, so a bare attribute means `true`. Default `false`.
- `speed` Optional
  - : A `number`: the playback rate, written to the element's `speed` attribute and read back as `playbackRate`. Default `1`.
- `tweenMs` Optional
  - : A `number`: the longest tween between frames, in milliseconds; `0` steps. Default: the element's `450`.
- `currentTime`
  - : A `model<number>`: seconds since the session's first frame, updated from every event. Supports `[(currentTime)]`; writing it seeks.
- `screen` Read only
  - : A `Signal<string | null>`: the screen shown, from the latest event.
- `element` Read only
  - : The `OtelSessionReplayElement` the directive sits on.

## Methods

Reached through a template reference (`#player="otelSessionReplay"`) or `viewChild(OtelSessionReplay)`.

- `play()`
  - : Starts playback. Returns a `Promise<void>`.
- `pause()`
  - : Pauses playback.
- `seek(seconds)`
  - : Moves to `seconds` since the first frame.

## Events

The element's own events, bound with Angular's event syntax. Under `strictTemplates`, `$event` is typed from the element's event map: a `CustomEvent<ReplayEventDetail>` whose `detail` is `{ currentTime, duration, screen, sessionId }`.

- `(loadedmetadata)`
  - : The first page loaded and the timeline is known.
- `(progress)`
  - : A later `ReplayLoader` page arrived.
- `(timeupdate)`
  - : The time moved: at most every 250 ms while playing, and on every paused redraw or seek.
- `(screenchange)`
  - : The screen shown changed.
- `(play)`, `(pause)`, `(ended)`
  - : Playback started, paused or reached the end.
- `(error)`
  - : Loading failed. `$event.detail` is `{ error }`.
- `(currentTimeChange)`
  - : The `currentTime` model's output.

## Description

The wrapper is a directive on the element, not a component that renders it. Every attribute, class, style and binding written on `<otel-session-replay>` stays on that element, with no forwarding code and no extra box in the layout. The directive declares no outputs named after the element's events: Angular subscribes a template's `(timeupdate)` both to the DOM event and to a same-named output, so such an output would call each handler twice. Binding the DOM events directly delivers each event once, with the same names and typed `$event`.

The directive matches the element's tag, so templates that import it need no `CUSTOM_ELEMENTS_SCHEMA`. It touches no DOM global on the server: attribute inputs render as host attributes, and `afterNextRender` registers the element with `defineOtelSessionReplay()` in the browser only, upgrades it, then assigns `source`. Server-rendered HTML carries the bare tag and hydrates without warnings.

The element sets its height to 600 px by default; set `style` or `class` to size it.

## Examples

### Play a session file with SSR hydration

The application is set up with `@angular/ssr` and `provideClientHydration()`. A relative URL resolves against `<base href>`.

```ts
import { Component, signal } from "@angular/core";
import { OtelSessionReplay, type ReplayEventDetail } from "@otel-session-replay/angular";

@Component({
  selector: "app-replay",
  imports: [OtelSessionReplay],
  template: `
    <otel-session-replay
      #player="otelSessionReplay"
      [source]="source"
      [speed]="speed()"
      [(currentTime)]="currentTime"
      (screenchange)="screen.set($event.detail.screen)"
      style="height: 640px"
      data-testid="replay"
    ></otel-session-replay>
    <button (click)="player.seek(31.2)">Seek to 31.2 s</button>
    <button (click)="speed.set(2)">2×</button>
    <output>{{ currentTime().toFixed(1) }}</output> s on <output>{{ screen() }}</output>
  `,
})
export class ReplayComponent {
  protected readonly source = "session.json.gz";
  protected readonly speed = signal(1);
  protected readonly currentTime = signal(0);
  protected readonly screen = signal<string | null>(null);
}
```

After **Seek to 31.2 s**, the outputs read `31.2` and `WebViewController` for the fixture `replay-lab.session.json.gz`.

### Page a session from a backend by `session.id`

A `ReplayLoader` returns one page per call; the viewer plays the first page as it arrives and appends the rest.

```ts
import { Component, input } from "@angular/core";
import { OtelSessionReplay, type ReplayLoader } from "@otel-session-replay/angular";

@Component({
  selector: "app-session",
  imports: [OtelSessionReplay],
  template: `<otel-session-replay [source]="loader" [sessionId]="sessionId()" autoplay (error)="onError($event.detail.error)"></otel-session-replay>`,
})
export class SessionComponent {
  readonly sessionId = input.required<string>();

  protected readonly loader: ReplayLoader = async ({ sessionId, cursor, signal }) => {
    const query = new URLSearchParams({ "session.id": sessionId ?? "" });
    if (cursor) query.set("cursor", cursor);
    const response = await fetch(`/api/replay?${query}`, { signal });
    return response.json(); // { records: ReplayRecord[], next: string | null }
  };

  protected onError(error: Error): void {
    console.error(error);
  }
}
```

### Call methods from the class

```ts
readonly player = viewChild.required(OtelSessionReplay);

restart(): void {
  this.player().seek(0);
  void this.player().play();
}
```

## Specifications

| Part | Specification |
| --- | --- |
| Records | [OpenTelemetry Logs Data Model](https://opentelemetry.io/docs/specs/otel/logs/data-model/) |
| `session.id` | [OpenTelemetry semantic conventions: Session](https://opentelemetry.io/docs/specs/semconv/general/session/) |
| Element | [HTML Standard: Custom elements](https://html.spec.whatwg.org/multipage/custom-elements.html) |

## Compatibility

| Dependency | Tested version |
| --- | --- |
| Angular (`core`, `ssr`, `build`) | 22.3.2, 22.3.0, 22.3.0 (peer `^22.0.0`) |
| ng-packagr | 22.3.0 |
| TypeScript | 6.0.3 |
| Browser | Chromium 159 (Playwright 1.65) |

## Related

- [`@otel-session-replay/element`](../element/src/element.ts): the custom element.
- [`@otel-session-replay/core`](../core/src/source.ts): `ReplaySource` and `ReplayLoader`.
- [`demos/angular`](../../demos/angular/): the Angular demo.
- [`@otel-session-replay/svelte`](../svelte/README.md): the Svelte component.
