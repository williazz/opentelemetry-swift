import { defineConfig, devices } from "@playwright/test";

export default defineConfig({
  testDir: "e2e",
  testIgnore: "sync.spec.ts",
  timeout: 60_000,
  fullyParallel: true,
  reporter: [["list"]],
  use: { ...devices["Desktop Chrome"], viewport: { width: 1000, height: 900 }, trace: "retain-on-failure" },
  webServer: [
    { command: "node demos/static/prepare.mjs && PORT=5180 node demos/static/serve.mjs", url: "http://localhost:5180/", reuseExistingServer: true },
    { command: "node demos/gallery/dev-all.mjs", url: "http://localhost:5173/", reuseExistingServer: true, timeout: 240_000 },
  ],
});
