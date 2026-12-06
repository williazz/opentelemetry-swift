import { copyFileSync } from "node:fs";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const embed = require.resolve("@otel-session-replay/element/embed");
copyFileSync(embed, new URL("./otel-session-replay.js", import.meta.url));
copyFileSync(new URL("../../fixtures/replay-lab.session.json.gz", import.meta.url), new URL("./session.json.gz", import.meta.url));
