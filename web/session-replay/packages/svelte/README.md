# OtelSessionReplay (Svelte)

**Experimental**

**`OtelSessionReplay`** is the Svelte 5 component of `@otel-session-replay/svelte`. It renders the [`<otel-session-replay>`](../element/src/element.ts) custom element, passes props to it and turns its events into callback props and bindable state.

```mermaid
flowchart LR
  app["Svelte app"] -- "props" --> wrapper["OtelSessionReplay"]
  wrapper -- ".source property,<br>attributes" --> element["#60;otel-session-replay#62;"]
  source[("ReplaySource<br>URL · Blob · records ·<br>ReplayLoader pages")] -- "records" --> element
  element -- "frames" --> canvas["canvas<br>(shadow DOM)"]
  element -. "timeupdate, screenchange, play, pause, ended, progress, loadedmetadata, error" .-> wrapper
  wrapper -. "currentTime, screen" .-> app
  classDef input fill:#fff2cc,stroke:#000,color:#b45f06
  classDef viewer fill:#cfe2f3,stroke:#000,color:#b45f06
  classDef output fill:#f4cccc,stroke:#000,color:#b45f06
  class app,source input
  class wrapper,element viewer
  class canvas output
```

Pale yellow: data the app owns. Pale blue: the wrapper and the element. Pale pink: what the user sees. Solid arrows carry data down; dotted arrows carry events and state back up.

## Properties

- `source` Optional
  - : A `ReplaySource`: a URL string or `URL`, a `File` or `Blob`, an `ArrayBuffer` or view, an array of replay records, a session file object, or an async `ReplayLoader` that returns pages. Set as the element's `source` property, so non-string values work. Default `null`.
- `sessionId` Optional
  - : A `string`: the `session.id` to play when the source holds several. Default: the earliest session.
- `autoplay` Optional
  - : A `boolean`: starts playback once the first page loads. Default `false`.
- `loop` Optional
  - : A `boolean`: restarts at the end. Default `false`.
- `speed` Optional
  - : A `number`: the playback rate, written to the element's `speed` attribute and read back as `playbackRate`. Default `1`.
- `hideControls` Optional
  - : A `boolean`: hides the built-in control bar. Default `false`.
- `tweenMs` Optional
  - : A `number`: the longest tween between frames, in milliseconds; `0` steps. Default: the element's `450`.
- `currentTime` Bindable
  - : A `number`: seconds since the session's first frame, updated from every event. Writing it seeks, as with `bind:currentTime` on `<video>`.
- `screen` Bindable, Read only
  - : A `string` or `null`: the screen shown, from the latest event.
- `element` Bindable, Read only
  - : The `OtelSessionReplayElement`, or `null` before mount.
- Other attributes
  - : `class`, `style`, `data-*`, `aria-*` and any other prop spread onto `<otel-session-replay>`.

## Methods

Reached through `bind:this`.

- `play()`
  - : Starts playback. Returns a `Promise<void>`. Before the session loads, playback starts once it does.
- `pause()`
  - : Pauses playback.
- `seek(seconds)`
  - : Moves to `seconds` since the first frame.

## Events

Callback props. Each receives the element's `CustomEvent`; `detail` is a `ReplayEventDetail` `{ currentTime, duration, screen, sessionId }`.

- `onloadedmetadata`
  - : The first page loaded and the timeline is known.
- `onprogress`
  - : A later `ReplayLoader` page arrived.
- `ontimeupdate`
  - : The time moved: at most every 250 ms while playing, and on every paused redraw or seek.
- `onscreenchange`
  - : The screen shown changed.
- `onplay`, `onpause`, `onended`
  - : Playback started, paused or reached the end.
- `onerror`
  - : Loading failed. `detail` is `{ error }`.

## Description

The component holds no rendering logic. It emits the bare `<otel-session-replay>` tag, so server HTML and hydration match; the element draws into its own shadow DOM. Importing the package touches no DOM global. The element is registered in `onMount` with `defineOtelSessionReplay()`, so it registers only in the browser; `source` is assigned after registration, which avoids an own property shadowing the element's setter.

The element sets its height to 600 px by default; set `style` or `class` to size it.

## Examples

### Play a session file with SSR

A SvelteKit page renders on the server and hydrates without warnings. `asset()` resolves the file under `paths.base`.

```svelte
<script lang="ts">
  import { asset } from "$app/paths";
  import { OtelSessionReplay } from "@otel-session-replay/svelte";

  let player: ReturnType<typeof OtelSessionReplay> | undefined = $state();
  let currentTime = $state(0);
  let screen: string | null = $state(null);
  let speed = $state(1);
</script>

<OtelSessionReplay
  bind:this={player}
  bind:currentTime
  bind:screen
  source={asset("session.json.gz")}
  {speed}
  style="height: 640px"
  data-testid="replay"
/>
<button onclick={() => player?.seek(31.2)}>Seek to 31.2 s</button>
<select bind:value={speed}>
  <option value={1}>1×</option>
  <option value={2}>2×</option>
</select>
<output>{currentTime.toFixed(1)}</output> s on <output>{screen}</output>
```

After **Seek to 31.2 s**, the outputs read `31.2` and `WebViewController` for the fixture `replay-lab.session.json.gz`.

### Page a session from a backend by `session.id`

A `ReplayLoader` returns one page per call; the viewer plays the first page as it arrives and appends the rest.

```svelte
<script lang="ts">
  import { OtelSessionReplay, type ReplayLoader } from "@otel-session-replay/svelte";

  let { sessionId }: { sessionId: string } = $props();

  const loader: ReplayLoader = async ({ sessionId, cursor, signal }) => {
    const query = new URLSearchParams({ "session.id": sessionId ?? "" });
    if (cursor) query.set("cursor", cursor);
    const response = await fetch(`/api/replay?${query}`, { signal });
    return response.json(); // { records: ReplayRecord[], next: string | null }
  };
</script>

<OtelSessionReplay source={loader} {sessionId} autoplay onerror={(event) => console.error(event.detail.error)} />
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
| Svelte | 5.60.2 (peer `^5.0.0`) |
| SvelteKit (SSR) | 3.5.0 |
| Vite | 8.4.1 |
| TypeScript | 6.0.3 |
| Browser | Chromium 159 (Playwright 1.65) |

## Related

- [`@otel-session-replay/element`](../element/src/element.ts): the custom element.
- [`@otel-session-replay/core`](../core/src/source.ts): `ReplaySource` and `ReplayLoader`.
- [`demos/svelte`](../../demos/svelte/): the SvelteKit demo.
- [`@otel-session-replay/angular`](../angular/README.md): the Angular directive.
