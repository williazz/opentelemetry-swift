import path from "node:path";
import { fileURLToPath } from "node:url";
import { expect, test } from "@playwright/test";
import { BAR, measure, serve } from "./live-sync.mjs";
import { STEP_MS } from "./sync-palette.mjs";

const ROOT = process.env.LIVE_SYNC_ROOT ?? path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const PAGES = [
  { kind: "h2h", url: "h2h.html?manifest=e2e/fixtures/sync/h2h.json" },
  { kind: "compare", url: "compare.html?manifest=e2e/fixtures/sync/runs.json" },
  { kind: "pair", name: "h2h recording beside replay", url: "h2h.html?manifest=e2e/fixtures/sync/holes.json" },
  { kind: "pair", name: "compare recording beside replay", url: "compare.html?manifest=e2e/fixtures/sync/holes.json" },
];

for (const { kind, name = kind, url } of PAGES) {
  test(`${name} keeps the replay on the recording's presented frame`, async ({ page, browserName }, testInfo) => {
    const server = await serve(ROOT, { mediaBytesPerSecond: 8_000 });
    try {
      const result = await measure(page, server, { url, kind, decode: "palette", browserName, palette: { t0: 1_765_000_000_000, stepMs: STEP_MS } });
      await testInfo.attach("live-sync.json", { body: JSON.stringify(result, null, 1), contentType: "application/json" });
      if (browserName === "chromium") {
        expect(result.recovery.find((r) => r.event === "stall")?.stalled, "the forced media stall made the video wait").toBe(true);
      }
      expect(result.undecoded, "samples whose replay colour code could not be read").toBe(0);
      expect(result.driftReportedMs.p95, "|drift| p95 from the page's reported time, ms").toBeLessThanOrEqual(BAR.driftP95Ms);
      expect(result.driftContentMs.p95, "|drift| p95 from the frame on screen, ms").toBeLessThanOrEqual(BAR.driftP95Ms);
      expect(result.eventOffsetMs.p95, "|event offset| p95, ms").toBeLessThanOrEqual(BAR.eventOffsetP95Ms);
      expect(result.unrecovered, "disruptions after which sync never returned").toBe(0);
      expect(result.recoveryMs.max, "recovery after a seek, speed change, hidden tab or stall, ms").toBeLessThanOrEqual(BAR.recoveryMaxMs);
    } finally {
      await server.close();
    }
  });
}
