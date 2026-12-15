import { fileURLToPath } from "node:url";

/** The web view page player, loaded on demand from beside the embed, so sessions without web views don't pay for rrweb. */
export const WEB_EMBED_FILE = "otel-session-replay-web.js";

const webBesideEmbed = {
  name: "web-beside-embed",
  setup(build) {
    build.onResolve({ filter: /^@otel-session-replay\/web$/ }, () => ({ path: `./${WEB_EMBED_FILE}`, external: true }));
  },
};

/** esbuild options for the self-contained embed bundle; shared by the build and the up-to-date test. */
export const EMBED_OPTIONS = {
  entryPoints: [fileURLToPath(new URL("./src/define.ts", import.meta.url))],
  alias: {
    "@otel-session-replay/core/render": fileURLToPath(new URL("../core/src/render.ts", import.meta.url)),
    "@otel-session-replay/core": fileURLToPath(new URL("../core/src/index.ts", import.meta.url)),
  },
  plugins: [webBesideEmbed],
  bundle: true,
  format: "esm",
  minify: true,
  target: "es2022",
  legalComments: "none",
  banner: { js: "/*! @otel-session-replay/element embed, Apache-2.0 */" },
};

/** esbuild options for the web view page player beside the embed: rrweb's replayer (MIT) and the overlay. */
export const WEB_EMBED_OPTIONS = {
  entryPoints: [fileURLToPath(new URL("../web/src/index.ts", import.meta.url))],
  alias: {
    "@otel-session-replay/core": fileURLToPath(new URL("../core/src/index.ts", import.meta.url)),
  },
  bundle: true,
  format: "esm",
  minify: true,
  target: "es2022",
  legalComments: "none",
  banner: { js: "/*! @otel-session-replay/web embed, Apache-2.0; includes @rrweb/replay and its dependencies, MIT; see THIRD_PARTY_NOTICES.md beside it */" },
};
