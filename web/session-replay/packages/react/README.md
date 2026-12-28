# `@otel-session-replay/react`

> **Experimental:** this package is experimental. Check the [compatibility](#compatibility) table before using it in production.

The **`OtelSessionReplay`** component of `@otel-session-replay/react` renders the `<otel-session-replay>` custom element in React: it hands the element a session to play and reports playback back to the app as callback props.

```mermaid
flowchart LR
  app["Your component"] -- "source, sessionId, speed, ..." --> wrapper["OtelSessionReplay"]
  app -- "ref: play(), pause(), seek()" --> wrapper
  wrapper -- ".source property, attributes" --> element["#lt;otel-session-replay#gt;"]
  element -- "fetch, parse, page by session.id" --> source[("ReplaySource")]
  element -- "tweened wireframes" --> canvas["canvas in shadow DOM"]
  element -. "timeupdate, screenchange, play, pause, ended, progress, loadedmetadata, error" .-> wrapper
  wrapper -. "onTimeUpdate(detail), onScreenChange(detail), ..." .-> app
  classDef react fill:#cfe2f3,stroke:#000,color:#b45f06
  classDef el fill:#fff2cc,stroke:#000,color:#b45f06
  classDef data fill:#f4cccc,stroke:#000,color:#b45f06
  class app,wrapper react
  class element,canvas el
  class source data
```

Blue boxes run in React, yellow ones inside the custom element, pink is the data. Solid arrows carry inputs; dotted arrows carry events.

## Properties

These are the props of `OtelSessionReplay`.

- `source` Optional
  - : A `ReplaySource`: a URL string or `URL`, a `File` or `Blob`, an `ArrayBuffer` or view, an array of replay records, a session-file object, or an async `ReplayLoader` that returns pages. The component sets it as the element's `source` property, so non-string sources work. A new value reloads the session.
- `sessionId` Optional
  - : A `string`: the `session.id` to play when the source holds several, and the one a `ReplayLoader` receives. Defaults to the earliest session.
- `autoplay` Optional
  - : A `boolean`: plays as soon as the first page loads.
- `loop` Optional
  - : A `boolean`: restarts at the end.
- `speed` Optional
  - : A `number`: the element's `playbackRate`. Defaults to `1`.
- `hideControls` Optional
  - : A `boolean`: hides the element's built-in play button, scrubber and speed menu.
- `tweenMs` Optional
  - : A `number`: the longest tween between captured frames, in milliseconds; `0` steps between frames. Defaults to `450`.
- Any other attribute Optional
  - : `className`, `style`, `id`, `data-*`, `aria-*` and DOM event handlers such as `onClick` pass through to the `<otel-session-replay>` element.

## Methods

A `ref` on `OtelSessionReplay` receives an `OtelSessionReplayHandle`.

- `play()`
  - : Starts playback and returns a `Promise<void>`. Before the session loads, it plays once the first page arrives.
- `pause()`
  - : Pauses playback.
- `seek(seconds)`
  - : Moves to `seconds` since the session's first frame.
- `element` Read only
  - : The `OtelSessionReplayElement`, or `null` before mount. It exposes `currentTime`, `duration`, `screen`, `paused`, `sessions` and `timeline`.
- `useOtelSessionReplay()`
  - : A hook, exported beside the component, that returns `{ currentTime, duration, screen, sessionId, paused, props, play, pause, seek }`. Spreading `props` onto `OtelSessionReplay` keeps the state in sync with the element's events.

## Events

Each callback receives the event's `detail`. All but `onError` receive a `ReplayEventDetail`: `{ currentTime, duration, screen, sessionId }`, with times in seconds.

- `onLoadedMetadata`
  - : Fires when the first page of the session loads.
- `onProgress`
  - : Fires when a `ReplayLoader` delivers a later page.
- `onTimeUpdate`
  - : Fires at most every 250 ms while playing, and on every seek.
- `onScreenChange`
  - : Fires when the screen shown changes.
- `onPlay`
  - : Fires when playback starts.
- `onPause`
  - : Fires when playback pauses.
- `onEnded`
  - : Fires when playback reaches the end without `loop`.
- `onError`
  - : Fires when the source cannot be loaded or parsed. Receives `{ error }`, an `Error`.

## Description

`OtelSessionReplay` has no rendering logic of its own. It renders a bare `<otel-session-replay>` tag, which draws into its own shadow DOM, so the server emits the tag and the browser fills it in after hydration.

The component registers the custom element in an effect, so importing it on the server touches no DOM global and server HTML hydrates without warnings. It then sets each input as an element property in its own effect, `source` last, and attaches every event with `addEventListener`. This behaves the same in React 18, which passes custom-element props as string attributes, and React 19, which sets properties.

The modules carry `"use client"`, so a server component can import the package. A function prop, such as a `ReplayLoader` or a callback, has to come from a client component.

`source` compares by identity. An inline array, object or loader reloads the session on every render; define it at module scope or memoize it with `useMemo` or `useCallback`.

## Examples

### Play a session file

```tsx
import { OtelSessionReplay, type ReplayEventDetail } from "@otel-session-replay/react";
import { useState } from "react";

export function Replay() {
  const [screen, setScreen] = useState<string | null>(null);
  return (
    <>
      <p>Screen: {screen}</p>
      <OtelSessionReplay
        source="/sessions/checkout.session.json.gz"
        speed={2}
        style={{ height: 640 }}
        onScreenChange={(detail: ReplayEventDetail) => setScreen(detail.screen)}
        onError={({ error }) => console.error(error)}
      />
    </>
  );
}
```

The element fetches the file, sniffs gzip, and plays it at twice real time; the paragraph follows each screen change.

### Drive playback from your own controls

```tsx
import { OtelSessionReplay, useOtelSessionReplay } from "@otel-session-replay/react";

export function Replay({ file }: { file: File }) {
  const replay = useOtelSessionReplay();
  return (
    <>
      <button onClick={() => (replay.paused ? replay.play() : replay.pause())}>{replay.paused ? "Play" : "Pause"}</button>
      <button onClick={() => replay.seek(31.2)}>Jump to 31.2 s</button>
      <output>{replay.currentTime.toFixed(1)} s, {replay.screen}</output>
      <OtelSessionReplay {...replay.props} source={file} hideControls style={{ height: 640 }} />
    </>
  );
}
```

A `File` from an `<input type="file">` plays without uploading it.

### Render on the server with Next.js

```tsx
// app/replay/page.tsx: a server component
import { ReplayPlayer } from "./replay-player";

export default function Page() {
  return <ReplayPlayer source="/sessions/checkout.session.json.gz" />;
}
```

```tsx
// app/replay/replay-player.tsx
"use client";

import { OtelSessionReplay, useOtelSessionReplay } from "@otel-session-replay/react";

export function ReplayPlayer({ source }: { source: string }) {
  const replay = useOtelSessionReplay();
  return (
    <>
      <output>{replay.currentTime.toFixed(1)}</output>
      <OtelSessionReplay {...replay.props} source={source} style={{ height: 640 }} />
    </>
  );
}
```

The server HTML contains `<otel-session-replay style="height:640px">`; the element registers and loads after hydration.

### Page a session from a backend by `session.id`

```tsx
"use client";

import { OtelSessionReplay, type ReplayLoader } from "@otel-session-replay/react";

const loadReplayPage: ReplayLoader = async ({ sessionId, cursor, signal }) => {
  const url = new URL(`/api/sessions/${encodeURIComponent(sessionId!)}/replay`, location.origin);
  if (cursor) url.searchParams.set("cursor", cursor);
  const response = await fetch(url, { signal });
  if (!response.ok) throw new Error(`replay page failed: HTTP ${response.status}`);
  const page: { otlp: object; next: string | null } = await response.json();
  return { data: page.otlp, next: page.next };
};

export function SessionReplay({ sessionId }: { sessionId: string }) {
  return <OtelSessionReplay key={sessionId} source={loadReplayPage} sessionId={sessionId} autoplay style={{ height: 640 }} />;
}
```

Each page holds an OTLP JSON log export; the loader runs until `next` is `null`. Playback starts with the first page, and later pages extend the timeline and fire `onProgress`. A new `source` aborts the pending request through `signal`. The element reads `sessionId` when it starts loading, so `key={sessionId}` remounts the player to fetch another session. Return `records` instead of `data` when the backend already sends normalized replay records.

## Specifications

| Part | Source |
| --- | --- |
| Element attributes, properties, methods and events | [`packages/element/src/element.ts`](../element/src/element.ts) |
| `ReplaySource`, `ReplayLoader`, `ReplayPage` | [`packages/core/src/source.ts`](../core/src/source.ts) |
| Custom elements | [HTML Standard, custom elements](https://html.spec.whatwg.org/multipage/custom-elements.html) |
| Custom elements in React | [react.dev: custom HTML elements](https://react.dev/reference/react-dom/components#custom-html-elements) |

## Compatibility

| Framework | Version tested | Rendering | Result |
| --- | --- | --- | --- |
| React | 18.3.1 | `renderToString`, `hydrateRoot` in `StrictMode` | No hydration warnings; props, events, `className`, `ref` work |
| React | 19.3.1 | Vite 8.4.1 SPA in `StrictMode` (`demos/react`) | Passes the demo checks |
| Next.js | 16.5.0 (React 19.3.1) | App Router SSR (`demos/next`) | No hydration warnings; passes the demo checks |

Tested in Chromium 159 through Playwright 1.65.2. The peer range is `react` `^18.0.0 || ^19.0.0`.

## Related

- [`<otel-session-replay>` source](../element/src/element.ts)
- [React demo](../../demos/react) and [Next.js demo](../../demos/next)
- [Plain HTML demo](../../demos/static/index.html)
