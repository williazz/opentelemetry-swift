import { readFileSync } from "node:fs";
import { build } from "esbuild";
import { expect, it } from "vitest";
// @ts-expect-error plain ESM build helper without types
import { EMBED_OPTIONS } from "../embed-options.mjs";

it("keeps the committed embed bundle (web/session-replay/embed/) in sync with the source", async () => {
  const result = await build({ ...EMBED_OPTIONS, write: false, outfile: "otel-session-replay.js" });
  const committed = readFileSync(new URL("../../../embed/otel-session-replay.js", import.meta.url), "utf8");
  expect(result.outputFiles[0]!.text).toBe(committed);
});
