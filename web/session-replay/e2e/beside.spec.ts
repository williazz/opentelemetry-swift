import path from "node:path";
import { fileURLToPath } from "node:url";
import { expect, test, type Page } from "@playwright/test";
import { serve } from "./live-sync.mjs";

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
let server: Awaited<ReturnType<typeof serve>>;

test.beforeAll(async () => {
  server = await serve(ROOT);
});
test.afterAll(async () => {
  await server.close();
});

const replay = (page: Page) => page.locator("#replay");
const part = (page: Page, name: string) => replay(page).locator(`[part~="${name}"]`);
const video = (page: Page) =>
  page.evaluate(() => {
    const v = document.querySelector("video")!;
    return { paused: v.paused, rate: v.playbackRate, time: v.currentTime };
  });

async function open(page: Page) {
  await page.goto(`${server.url}/e2e/sync/index.html?mode=beside`);
  await expect.poll(() => replay(page).evaluate((el) => (el as unknown as { duration: number }).duration)).toBeGreaterThan(30);
  await expect.poll(() => page.evaluate(() => document.querySelector("video")!.readyState)).toBeGreaterThanOrEqual(2);
}

test("a beside recording sits left of the replay at its height, inside the stage", async ({ page }) => {
  await open(page);
  const v = (await page.locator("video").boundingBox())!;
  const c = (await part(page, "canvas").boundingBox())!;
  const stage = (await part(page, "stage").boundingBox())!;
  expect(Math.abs(v.height - c.height)).toBeLessThanOrEqual(1);
  expect(v.x + v.width).toBeLessThanOrEqual(c.x);
  expect(v.x).toBeGreaterThanOrEqual(stage.x);
  expect(c.x + c.width).toBeLessThanOrEqual(stage.x + stage.width + 1);
});

test("one control bar plays, skips and speeds up the recording and the replay together", async ({ page }) => {
  await open(page);
  await part(page, "big-play-button").click();
  await expect.poll(async () => (await video(page)).paused).toBe(false);
  await replay(page).hover();
  await part(page, "play-button").click();
  await expect.poll(async () => (await video(page)).paused).toBe(true);
  const before = (await video(page)).time;
  const replayBefore = await replay(page).evaluate((el) => (el as unknown as { currentTime: number }).currentTime);
  await part(page, "skip-forward-button").click();
  await expect.poll(async () => (await video(page)).time).toBeCloseTo(before + 10, 0);
  await expect
    .poll(() => replay(page).evaluate((el) => (el as unknown as { currentTime: number }).currentTime))
    .toBeCloseTo(replayBefore + 10, 0);
  await part(page, "speed").click();
  await part(page, "speed-menu").getByRole("menuitemradio", { name: "2×" }).click();
  expect((await video(page)).rate).toBe(2);
});

test("a renderer draws the stage and the hover preview in place of renderAt", async ({ page }) => {
  await open(page);
  await replay(page).evaluate((el) => {
    const calls: boolean[] = [];
    (window as unknown as { calls: boolean[] }).calls = calls;
    (el as unknown as { renderer: unknown }).renderer = (ctx: CanvasRenderingContext2D, _timeline: unknown, _timeMs: number, options: { touches?: boolean }) => {
      calls.push(options.touches === false);
      ctx.fillStyle = "#E69F00";
      ctx.fillRect(0, 0, ctx.canvas.width, ctx.canvas.height);
    };
  });
  const centre = await replay(page).evaluate((el) => {
    const canvas = el.shadowRoot!.querySelector("canvas.view") as HTMLCanvasElement;
    return Array.from(canvas.getContext("2d")!.getImageData(canvas.width / 2, canvas.height / 2, 1, 1).data.slice(0, 3));
  });
  expect(centre).toEqual([230, 159, 0]);
  const scrub = (await part(page, "scrubber").boundingBox())!;
  await page.mouse.move(scrub.x + scrub.width * 0.3, scrub.y + scrub.height / 2);
  await page.mouse.move(scrub.x + scrub.width * 0.31, scrub.y + scrub.height / 2);
  await expect(part(page, "preview")).toBeVisible();
  await expect.poll(() => page.evaluate(() => (window as unknown as { calls: boolean[] }).calls.includes(true))).toBe(true);
});
