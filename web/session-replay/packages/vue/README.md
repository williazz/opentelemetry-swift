# @otel-session-replay/vue

**Experimental**

**`OtelSessionReplay`**, in the `@otel-session-replay/vue` package, is a Vue 3 component that renders the [`<otel-session-replay>`](../element/src/element.ts) custom element, passing it props and re-emitting its events, so a Vue or Nuxt app can play an OpenTelemetry session replay with no rendering logic of its own.

```mermaid
flowchart LR
  app["Vue app<br/>props and v-model"]
  wrapper["OtelSessionReplay<br/>(this package)"]
  element["&lt;otel-session-replay&gt;<br/>custom element"]
  canvas["canvas<br/>in shadow DOM"]
  app -- "source, sessionId, speed, …" --> wrapper
  wrapper -- ".source property, attributes" --> element
  element -- "tweened wireframes" --> canvas
  element -. "CustomEvent detail" .-> wrapper
  wrapper -. "emits, update:currentTime" .-> app
  classDef app fill:#fff2cc,stroke:#000,color:#b45f06
  classDef wrap fill:#cfe2f3,stroke:#000,color:#b45f06
  classDef el fill:#f4cccc,stroke:#000,color:#b45f06
  class app app
  class wrapper wrap
  class element,canvas el
```

Solid arrows carry data down to the canvas; dotted arrows carry events back to the app.

## Properties

- `source` Optional
  - : A `ReplaySource`: a URL string or `URL`, a `File` or `Blob`, an `ArrayBuffer` or typed array, an array of replay records, a session file object, or an async `ReplayLoader` that returns pages. Set as the element's `source` property, never as an attribute. A new value reloads the session.
- `sessionId` Optional
  - : A `string`: the `session.id` to play when the source holds several, and the `sessionId` a `ReplayLoader` receives. Default: the earliest session.
- `autoplay` Optional
  - : A `boolean`: starts playback once the first page loads. Default `false`.
- `loop` Optional
  - : A `boolean`: restarts from the first frame at the end. Default `false`.
- `speed` Optional
  - : A `number`: the element's `playbackRate`. Default `1`.
- `hideControls` Optional
  - : A `boolean`: hides the element's built-in play button, scrubber, speed menu and screen name. Default `false`.
- `tweenMs` Optional
  - : A `number`: the longest tween between captured frames, in milliseconds; `0` steps from frame to frame. Default `450`.
- `currentTime` Optional
  - : A `number`: seconds since the session's first frame. Bind it with `v-model:currentTime`; a value the component did not emit seeks, once the session has loaded.

Other attributes, such as `class`, `style` and `data-testid`, fall through to `<otel-session-replay>`.

## Methods

The component exposes these through a template ref:

- `play()`
  - : Starts playback and returns a `Promise<void>`. Before the session loads, playback starts once it does.
- `pause()`
  - : Pauses playback.
- `seek(seconds)`
  - : Moves to `seconds` since the first frame.
- `element` Read only
  - : The `OtelSessionReplayElement`, or `null` before mount, for anything else the element offers, such as `duration`, `screen`, `sessions` and `timeline`.

## Events

Each event's payload is the element's `CustomEvent.detail`. For all but `error` it is a `ReplayEventDetail`: `{ currentTime, duration, screen, sessionId }`.

- `loadedmetadata`
  - : The first page of the session has loaded.
- `progress`
  - : A later page from a `ReplayLoader` has extended the session.
- `timeupdate`
  - : The playhead moved: at most every 250 ms while playing, and on each seek or redraw while paused.
- `screenchange`
  - : The screen shown changed. `screen` is `app.screen.name` or the top view controller.
- `play`, `pause`, `ended`
  - : Playback started, paused or reached the last frame.
- `error`
  - : Loading failed. The payload is `{ error }`, an `Error`.
- `update:currentTime`
  - : Emitted with each `timeupdate`, carrying `currentTime`, for `v-model:currentTime`.

## Description

The component renders only the `<otel-session-replay>` tag; the element draws into its own shadow DOM. Boolean and numeric props become attributes (`session-id`, `autoplay`, `loop`, `speed`, `hide-controls`, `tween-ms`), so server-rendered HTML carries them. `source` stays out of the HTML and is set as a property after mount, so non-string sources work; a reactive array is unwrapped with `toRaw` first.

Importing the package touches no DOM globals. The component registers the element with `defineOtelSessionReplay()` in `onMounted`, which runs only in the browser and after hydration, so the server emits a bare `<otel-session-replay>` tag and the client hydrates it without mismatches. The element then upgrades in place and loads `source`.

Templates that write `<otel-session-replay>` directly need `isCustomElement: (tag) => tag === "otel-session-replay"` in the Vue compiler options. Templates that use only `OtelSessionReplay` don't.

## Examples

### Play a session file with outside controls

```vue
<script setup lang="ts">
import { OtelSessionReplay } from "@otel-session-replay/vue";
import { ref } from "vue";

const replay = ref<InstanceType<typeof OtelSessionReplay> | null>(null);
const currentTime = ref(0);
const screen = ref<string | null>(null);
const speed = ref(1);
</script>

<template>
  <OtelSessionReplay
    ref="replay"
    v-model:current-time="currentTime"
    source="/session.json.gz"
    :speed="speed"
    style="height: 640px"
    @screenchange="screen = $event.screen"
  />
  <button @click="replay?.play()">Play</button>
  <button @click="replay?.pause()">Pause</button>
  <button @click="replay?.seek(31.2)">Seek</button>
  <select v-model.number="speed">
    <option v-for="rate in [0.5, 1, 2, 4]" :key="rate" :value="rate">{{ rate }}×</option>
  </select>
  <output>{{ currentTime.toFixed(1) }} s, {{ screen }}</output>
</template>
```

After **Seek**, the output reads `31.2 s, WebViewController` for the `replay-lab` fixture.

### Render on the server with Nuxt

```vue
<!-- app/app.vue -->
<script setup lang="ts">
import { OtelSessionReplay } from "@otel-session-replay/vue";

const source = `${useRuntimeConfig().app.baseURL}session.json.gz`;
</script>

<template>
  <OtelSessionReplay :source="source" autoplay style="height: 640px" />
</template>
```

The server responds with `<otel-session-replay autoplay style="height:640px;"></otel-session-replay>`, and the browser hydrates it with no warnings. No `<ClientOnly>` is needed.

### Page a session from a backend by `session.id`

```vue
<script setup lang="ts">
import { OtelSessionReplay, type ReplayLoader } from "@otel-session-replay/vue";
import { computed } from "vue";

const props = defineProps<{ sessionId: string }>();

const loader = computed<ReplayLoader>(() => {
  const sessionId = props.sessionId;
  return async ({ cursor, signal }) => {
    const url = new URL(`/api/sessions/${encodeURIComponent(sessionId)}/replay`, location.origin);
    if (cursor) url.searchParams.set("cursor", cursor);
    const response = await fetch(url, { signal });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    return response.json(); // { records: ReplayRecord[], next: string | null }
  };
});
</script>

<template>
  <OtelSessionReplay
    :source="loader"
    :session-id="props.sessionId"
    autoplay
    @progress="(d) => console.log(`${d.duration} s loaded`)"
    @error="(e) => console.error(e.error)"
  />
</template>
```

The element calls `loader` with `cursor: undefined`, then with each `next` until a page has none. Playback can start after the first page; each later page fires `progress`. A page may return raw `data` (OTLP JSON or protobuf, a session file, gzip or not) instead of `records`. A new `source` aborts `signal` and reloads; a new `sessionId` alone only picks among the sessions already loaded, so the loader is a `computed` that changes with it.

## Specifications

| Part | Source |
| --- | --- |
| Custom element, upgrade on `define` | [HTML Standard: custom elements](https://html.spec.whatwg.org/multipage/custom-elements.html) |
| Props, emits, `v-model:currentTime` | [Vue: component v-model](https://vuejs.org/guide/components/v-model.html) |
| `<otel-session-replay>` API | [`element.ts`](../element/src/element.ts) in `@otel-session-replay/element` |
| `ReplaySource`, `ReplayLoader` | [`source.ts`](../core/src/source.ts) in `@otel-session-replay/core` |

## Compatibility

| Runtime | Version tested | Result |
| --- | --- | --- |
| Vue (peer `^3.5.0`) | 3.5.47 | Client render, props, emits, `v-model`, exposed methods |
| Nuxt | 4.7.1 (Nitro 2.14.0, Vite 8.4.1) | SSR in dev and production build; no hydration warnings |
| Vite + `@vitejs/plugin-vue` | 8.4.1, 6.1.1 | Build and HMR |
| Chromium | Playwright 1.65.2 headless shell | Demos `demo-vue` and `demo-nuxt` |

## Related

- [`@otel-session-replay/element`](../element/), the custom element this component wraps
- [`@otel-session-replay/core`](../core/), parsing, timeline and canvas rendering
- [`demos/vue`](../../demos/vue/) and [`demos/nuxt`](../../demos/nuxt/)
- [`SessionReplay`](../../../../Sources/Instrumentation/SessionReplay/README.md), the iOS instrumentation that records sessions
