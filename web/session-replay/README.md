# Session replay viewer

**Experimental**

**`<otel-session-replay>`** plays iOS session replay from OpenTelemetry logs on any web page: one script tag, no build step, no framework. Thin wrappers make it idiomatic in React, Vue, Svelte and Angular, and it renders on the server in Next.js, Nuxt and SvelteKit.

```html
<script type="module" src="https://cdn.jsdelivr.net/gh/williazz/opentelemetry-swift@93a84ef8/web/session-replay/embed/otel-session-replay.js"></script>
<otel-session-replay src="session.json.gz"></otel-session-replay>
```

Make `session.json.gz` from your app's OTLP log export, then host both files anywhere:

```bash
cd web/session-replay && pnpm install && pnpm build
node packages/core/bin/otel-session-replay.mjs export logs.jsonl -o session.json.gz
```

```mermaid
flowchart LR
  A["iOS app<br/>SessionReplay"]:::outside -- "OTLP logs<br/>session.replay.*" --> B["collector or store<br/>Loki, files, any OTLP sink"]:::outside
  B -- "otel-session-replay export" --> C["session.json.gz<br/>79 KB for 70 s"]:::step
  B -. "ReplayLoader<br/>pages by session.id" .-> E
  C --> D["embed/otel-session-replay.js<br/>48.9 kB, 17.2 kB gzipped"]:::step
  D --> E["&lt;otel-session-replay&gt;"]:::step
  E --> F["plain HTML"]:::outside
  E --> G["React · Next.js"]:::outside
  E --> H["Vue · Nuxt"]:::outside
  E --> I["Svelte · SvelteKit"]:::outside
  E --> J["Angular"]:::outside
  classDef step fill:#fff2cc,stroke:#000,color:#000
  classDef outside fill:#cfe2f3,stroke:#000,color:#000
```

## Packages

| Package | What it is | Size (min) | Gzipped |
| --- | --- | --- | --- |
| [`embed/otel-session-replay.js`](embed/otel-session-replay.js) | The element and core in one self-contained ES module, committed for script-tag use | 48.9 kB | 17.2 kB |
| [`@otel-session-replay/core`](packages/core/README.md) | Parse OTLP JSON and protobuf, group by `session.id`, apply snapshots and mutations, tween, clock, canvas renderer and the deterministic `renderAt`; the `otel-session-replay` CLI, which lists, exports and renders sessions to PNG | 21.1 kB | 8.2 kB |
| [`@otel-session-replay/element`](packages/element/README.md) | The `<otel-session-replay>` custom element, with video-player controls | 25.7 kB | 8.5 kB |
| [`@otel-session-replay/react`](packages/react/README.md) | React 18 and 19 component | 2.0 kB | 0.9 kB |
| [`@otel-session-replay/vue`](packages/vue/README.md) | Vue 3 component | 1.7 kB | 0.8 kB |
| [`@otel-session-replay/svelte`](packages/svelte/README.md) | Svelte 5 component | 1.9 kB | 0.9 kB |
| [`@otel-session-replay/angular`](packages/angular/README.md) | Angular standalone directive on the `otel-session-replay` tag | 4.5 kB | 1.3 kB |

Sizes are esbuild-minified and gzip -9 bytes, with dependencies left external, so wrapper sizes exclude the element, core and framework they depend on; the Svelte component is measured compiled for the client. None of the packages is published to npm yet; use them from this workspace.

Every wrapper takes the same inputs and emits the same events: `source` (a URL, `File`, records, a session-file object, or an async loader that pages by `session.id`), `sessionId`, `autoplay`, `loop`, `speed`, `hideControls` and `tweenMs`; `play()`, `pause()` and `seek(seconds)`; and `loadedmetadata`, `timeupdate`, `screenchange`, `play`, `pause`, `ended`, `progress` and `error`, each carrying `currentTime`, `duration`, `screen` and `sessionId`.

## Why a custom element, and why here

A custom element is the one component model every framework renders: it needs no runtime, it isolates its styles in shadow DOM, and server HTML of a bare tag hydrates without a mismatch because the element draws only into its shadow root. So the player lives once, in `element`, and each wrapper is a few dozen lines that map props and events to the framework's idiom. Canvas rather than DOM keeps a 1,500-wireframe frame to one draw call per wireframe, at the display's refresh rate.

The workspace sits in `web/session-replay/` of the fork, beside the Swift module that writes the format, so a format change and its viewer change land in one commit and the fixtures come from the same revision. It is outside `Sources/` and `Examples/`, so SwiftPM never sees it, and it has its own pnpm workspace and lockfile, so the Swift CI is untouched. `Examples/SessionReplayPlayer/` remains the eval's player. If the viewer is upstreamed, it moves as a unit to a JavaScript home such as opentelemetry-js-contrib; nothing in it depends on the Swift tree.

## Develop

```bash
cd web/session-replay
pnpm install && pnpm build        # every package; refreshes embed/
pnpm test                         # unit tests: core and the embed bundle
node demos/gallery/dev-all.mjs    # the gallery on :5173, with every demo behind it, hot-reloading
pnpm e2e                          # Playwright: every demo renders, seeks, plays, changes speed, hydrates cleanly
```

The gallery shows every framework's demo playing the same session, at `/`, each demo alone at `/<framework>/`, the plain-HTML page at `/static/`, and a demo beside the session's Revyl recording at `/compare/`. `demos/static/` is the plain page on its own: `node demos/static/prepare.mjs && node demos/static/serve.mjs`.

To render frames without a browser, for an eval or a thumbnail, `renderAt(ctx, timeline, timeMs)` draws exactly what the element shows at a time, deterministically, in Node or a browser, and `otel-session-replay render` writes a time range at a given fps to PNGs; see [the core reference](packages/core/README.md).

The fixtures in [`fixtures/`](fixtures/README.md) are real Replay Lab sessions captured on a Revyl simulator.

## Related

- [`<otel-session-replay>` reference](packages/element/README.md)
- [SessionReplay, the iOS instrumentation and wire format](../../Sources/Instrumentation/SessionReplay/README.md)
