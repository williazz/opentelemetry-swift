import path from "node:path";
import { fileURLToPath } from "node:url";
import { expect, test } from "@playwright/test";
import { BAR, measure, serve } from "./live-sync.mjs";
import { STEP_MS } from "./sync-palette.mjs";

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const only = process.env.E2E_DEMOS?.split(",");

test.describe("live sync", () => {
  test.skip(!!only && !only.includes("sync"), "E2E_DEMOS excludes sync");
  for (const { name, query } of [
    { name: "syncTo keeps <otel-session-replay> on the recording's presented frame", query: "" },
    { name: "syncTo keeps the replay on the presented frame of the recording beside it in the stage", query: "&mode=beside" },
  ]) {
    test(name, async ({ page, browserName }, testInfo) => {
      const server = await serve(ROOT, { mediaBytesPerSecond: 8_000 });
      try {
        const result = await measure(page, server, { url: `e2e/sync/index.html?manifest=../../fixtures/sync/runs.json${query}`, kind: "element",
          decode: "palette", browserName, palette: { t0: 1_765_000_000_000, stepMs: STEP_MS } });
        await testInfo.attach("live-sync.json", { body: JSON.stringify(result, null, 1), contentType: "application/json" });
        if (browserName === "chromium") {
          expect(result.recovery.find((r) => r.event === "stall")?.stalled, "the forced media stall made the video wait").toBe(true);
        }
        expect(result.undecoded, "samples whose replay colour code could not be read").toBe(0);
        expect(result.driftReportedMs.p95, "|drift| p95 from the element's currentTime, ms").toBeLessThanOrEqual(BAR.driftP95Ms);
        expect(result.driftContentMs.p95, "|drift| p95 from the frame on screen, ms").toBeLessThanOrEqual(BAR.driftP95Ms);
        expect(result.eventOffsetMs.p95, "|event offset| p95, ms").toBeLessThanOrEqual(BAR.eventOffsetP95Ms);
        expect(result.unrecovered, "disruptions after which sync never returned").toBe(0);
        expect(result.recoveryMs.max, "recovery after a seek, speed change, hidden tab or stall, ms").toBeLessThanOrEqual(BAR.recoveryMaxMs);
      } finally {
        await server.close();
      }
    });
  }
});
