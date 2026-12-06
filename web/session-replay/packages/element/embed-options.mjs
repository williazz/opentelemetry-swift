import { fileURLToPath } from "node:url";

/** esbuild options for the self-contained embed bundle; shared by the build and the up-to-date test. */
export const EMBED_OPTIONS = {
  entryPoints: [fileURLToPath(new URL("./src/define.ts", import.meta.url))],
  bundle: true,
  format: "esm",
  minify: true,
  target: "es2022",
  legalComments: "none",
  banner: { js: "/*! @otel-session-replay/element embed, Apache-2.0 */" },
};
