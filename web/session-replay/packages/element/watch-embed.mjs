import { context } from "esbuild";
import { EMBED_OPTIONS } from "./embed-options.mjs";

const ctx = await context({ ...EMBED_OPTIONS, outfile: new URL("./dist/otel-session-replay.js", import.meta.url).pathname, logLevel: "info" });
await ctx.watch();
