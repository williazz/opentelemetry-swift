import { build } from "esbuild";
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { gzipSync } from "node:zlib";

import { EMBED_OPTIONS } from "./embed-options.mjs";

const outfile = "dist/otel-session-replay.js";
await build({ ...EMBED_OPTIONS, outfile });
mkdirSync("../../embed", { recursive: true });
copyFileSync(outfile, "../../embed/otel-session-replay.js");
const bytes = readFileSync(outfile);
const sizes = { file: outfile, bytes: bytes.length, gzipBytes: gzipSync(bytes, { level: 9 }).length };
writeFileSync("dist/embed-size.json", JSON.stringify(sizes, null, 2) + "\n");
console.log(`${outfile}: ${sizes.bytes} B, ${sizes.gzipBytes} B gzipped`);
