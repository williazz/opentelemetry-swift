import { readFileSync } from "node:fs";
import { build } from "esbuild";
import { expect, it } from "vitest";
// @ts-expect-error plain ESM build helper without types
import { EMBED_OPTIONS, WEB_EMBED_FILE, WEB_EMBED_OPTIONS } from "../embed-options.mjs";

it("keeps the committed embed bundle (web/session-replay/embed/) in sync with the source", async () => {
  const result = await build({ ...EMBED_OPTIONS, write: false, outfile: "otel-session-replay.js" });
  const committed = readFileSync(new URL("../../../embed/otel-session-replay.js", import.meta.url), "utf8");
  expect(result.outputFiles[0]!.text).toBe(committed);
});

it("keeps the committed web view player beside the embed in sync with the source", async () => {
  const result = await build({ ...WEB_EMBED_OPTIONS, write: false, outfile: WEB_EMBED_FILE });
  const committed = readFileSync(new URL(`../../../embed/${WEB_EMBED_FILE}`, import.meta.url), "utf8");
  expect(result.outputFiles[0]!.text).toBe(committed);
  const embed = await build({ ...EMBED_OPTIONS, write: false, outfile: "otel-session-replay.js" });
  expect(embed.outputFiles[0]!.text).toContain(`import("./${WEB_EMBED_FILE}")`);
});
