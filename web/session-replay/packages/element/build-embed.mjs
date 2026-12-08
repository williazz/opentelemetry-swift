import { build } from "esbuild";
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { gzipSync } from "node:zlib";

import { EMBED_OPTIONS, WEB_EMBED_FILE, WEB_EMBED_OPTIONS } from "./embed-options.mjs";

mkdirSync("../../embed", { recursive: true });
const sizes = [];
for (const [options, name] of [[EMBED_OPTIONS, "otel-session-replay.js"], [WEB_EMBED_OPTIONS, WEB_EMBED_FILE]]) {
  const outfile = `dist/${name}`;
  await build({ ...options, outfile });
  copyFileSync(outfile, `../../embed/${name}`);
  const bytes = readFileSync(outfile);
  sizes.push({ file: outfile, bytes: bytes.length, gzipBytes: gzipSync(bytes, { level: 9 }).length });
  console.log(`${outfile}: ${bytes.length} B, ${sizes.at(-1).gzipBytes} B gzipped`);
}
writeFileSync("dist/embed-size.json", JSON.stringify(sizes[0], null, 2) + "\n");
writeFileSync("dist/embed-web-size.json", JSON.stringify(sizes[1], null, 2) + "\n");
