import { copyFileSync, mkdirSync } from "node:fs";

mkdirSync(new URL("./public/", import.meta.url), { recursive: true });
copyFileSync(new URL("../../fixtures/replay-lab.session.json.gz", import.meta.url), new URL("./public/session.json.gz", import.meta.url));
