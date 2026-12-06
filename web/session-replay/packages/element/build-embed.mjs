import { build } from "esbuild";
import { readFileSync, writeFileSync } from "node:fs";
import { gzipSync } from "node:zlib";

const outfile = "dist/otel-session-replay.js";
await build({
  entryPoints: ["src/define.ts"],
  bundle: true,
  format: "esm",
  minify: true,
  target: "es2022",
  outfile,
  legalComments: "none",
  banner: { js: "/*! @otel-session-replay/element embed, Apache-2.0 */" },
});
const bytes = readFileSync(outfile);
const sizes = { file: outfile, bytes: bytes.length, gzipBytes: gzipSync(bytes, { level: 9 }).length };
writeFileSync("dist/embed-size.json", JSON.stringify(sizes, null, 2) + "\n");
console.log(`${outfile}: ${sizes.bytes} B, ${sizes.gzipBytes} B gzipped`);
