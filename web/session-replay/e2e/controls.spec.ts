import { expect, test, type Page } from "@playwright/test";

const URL = "http://localhost:5180/";
const replay = (page: Page) => page.locator("[data-testid=replay]");
const prop = <T>(page: Page, name: string) => replay(page).evaluate((el, n) => (el as unknown as Record<string, T>)[n], name);
const part = (page: Page, name: string) => replay(page).locator(`[part~="${name}"]`);
const idle = (page: Page) => replay(page).evaluate((el) => el.shadowRoot!.querySelector(".root")!.classList.contains("idle"));

async function open(page: Page) {
  await page.goto(URL);
  await expect.poll(() => prop<number>(page, "duration")).toBeGreaterThan(60);
}

test("the centre button and the bar's button play and pause, firing the same events", async ({ page }) => {
  await open(page);
  await replay(page).evaluate((el) => {
    (window as unknown as { events: string[] }).events = [];
    for (const type of ["play", "pause"]) el.addEventListener(type, () => (window as unknown as { events: string[] }).events.push(type));
  });
  await expect(part(page, "big-play-button")).toHaveAttribute("aria-label", "Play");
  await part(page, "big-play-button").click();
  await expect.poll(() => prop<boolean>(page, "paused")).toBe(false);
  await expect(part(page, "play-button")).toHaveAttribute("aria-label", "Pause");
  await part(page, "play-button").click();
  await expect.poll(() => prop<boolean>(page, "paused")).toBe(true);
  expect(await page.evaluate(() => (window as unknown as { events: string[] }).events)).toEqual(["play", "pause"]);
});

test("clicking the replay toggles playback", async ({ page }) => {
  await open(page);
  const box = (await replay(page).boundingBox())!;
  await page.mouse.click(box.x + 40, box.y + 60);
  await expect.poll(() => prop<boolean>(page, "paused")).toBe(false);
  await page.mouse.click(box.x + 40, box.y + 60);
  await expect.poll(() => prop<boolean>(page, "paused")).toBe(true);
});

test("the bar hides after inactivity while playing and returns on pointer movement", async ({ page }) => {
  await open(page);
  const box = (await replay(page).boundingBox())!;
  await page.mouse.move(box.x + 40, box.y + 60);
  await replay(page).evaluate((el) => (el as unknown as { play(): Promise<void> }).play());
  expect(await idle(page)).toBe(false);
  await expect.poll(() => idle(page), { timeout: 5000 }).toBe(true);
  await page.mouse.move(box.x + 60, box.y + 80);
  expect(await idle(page)).toBe(false);
  await replay(page).evaluate((el) => (el as unknown as { pause(): void }).pause());
  await page.waitForTimeout(3000);
  expect(await idle(page)).toBe(false);
});

test("skip buttons and arrow keys move 10 seconds; space, k, m and f act", async ({ page }) => {
  await open(page);
  await replay(page).evaluate((el) => (el as unknown as { seek(s: number): void }).seek(30));
  await part(page, "skip-forward-button").click();
  expect(await prop<number>(page, "currentTime")).toBeCloseTo(40, 1);
  await part(page, "skip-back-button").click();
  expect(await prop<number>(page, "currentTime")).toBeCloseTo(30, 1);
  await replay(page).focus();
  await page.keyboard.press("ArrowRight");
  expect(await prop<number>(page, "currentTime")).toBeCloseTo(40, 1);
  await page.keyboard.press("ArrowLeft");
  await page.keyboard.press("ArrowLeft");
  expect(await prop<number>(page, "currentTime")).toBeCloseTo(20, 1);
  await page.keyboard.press("k");
  await expect.poll(() => prop<boolean>(page, "paused")).toBe(false);
  await page.keyboard.press(" ");
  await expect.poll(() => prop<boolean>(page, "paused")).toBe(true);
  await expect(part(page, "markers-button")).toHaveAttribute("aria-pressed", "true");
  await page.keyboard.press("m");
  await expect(part(page, "markers-button")).toHaveAttribute("aria-pressed", "false");
  await expect(part(page, "markers")).toBeHidden();
  await page.keyboard.press("f");
  await expect.poll(() => page.evaluate(() => document.fullscreenElement?.tagName.toLowerCase() ?? null)).toBe("otel-session-replay");
  await expect(part(page, "fullscreen-button")).toHaveAttribute("aria-label", "Exit full screen");
  await page.keyboard.press("f");
  await expect.poll(() => page.evaluate(() => document.fullscreenElement)).toBe(null);
});

test("the scrubber seeks, previews on hover and shows markers", async ({ page }) => {
  await open(page);
  expect(await part(page, "marker").count()).toBeGreaterThan(20);
  expect(await part(page, "marker-navigation").count()).toBe(17);
  const scrub = part(page, "scrubber");
  const box = (await scrub.boundingBox())!;
  await page.mouse.move(box.x + box.width * 0.45, box.y + box.height / 2);
  await expect(part(page, "preview")).toBeVisible();
  await expect(part(page, "preview")).toContainText(/0:3\d/);
  await page.mouse.click(box.x + box.width * 0.45, box.y + box.height / 2);
  const duration = await prop<number>(page, "duration");
  expect(await prop<number>(page, "currentTime")).toBeCloseTo(duration * 0.45, 0);
  await expect(scrub).toHaveAttribute("aria-valuetext", /^0:3\d of 1:09$/);
  await scrub.focus();
  await page.keyboard.press("Home");
  expect(await prop<number>(page, "currentTime")).toBe(0);
});

test("the speed menu sets playbackRate, and the attribute updates the menu", async ({ page }) => {
  await open(page);
  await part(page, "speed").click();
  await expect(part(page, "speed-menu")).toBeVisible();
  await part(page, "speed-menu").getByRole("menuitemradio", { name: "2×" }).click();
  expect(await prop<number>(page, "playbackRate")).toBe(2);
  await expect(part(page, "speed-menu")).toBeHidden();
  await expect(part(page, "speed")).toHaveText("2×");
  await replay(page).evaluate((el) => el.setAttribute("speed", "0.5"));
  await expect(part(page, "speed")).toHaveText("0.5×");
});

test("hide-controls removes the built-in controls and leaves clicks to the page", async ({ page }) => {
  await open(page);
  await replay(page).evaluate((el) => el.setAttribute("hide-controls", ""));
  await expect(part(page, "controls")).toBeHidden();
  await expect(part(page, "big-play-button")).toBeHidden();
  const box = (await replay(page).boundingBox())!;
  await page.mouse.click(box.x + 40, box.y + 60);
  await page.waitForTimeout(200);
  expect(await prop<boolean>(page, "paused")).toBe(true);
});

test.describe("on a touch screen", () => {
  test.use({ hasTouch: true, isMobile: true, viewport: { width: 390, height: 844 } });

  test("a tap shows or hides the bar, and the centre button plays", async ({ page }) => {
    await open(page);
    await part(page, "big-play-button").tap();
    await expect.poll(() => prop<boolean>(page, "paused")).toBe(false);
    const box = (await replay(page).boundingBox())!;
    await page.touchscreen.tap(box.x + 30, box.y + 80);
    await expect.poll(() => idle(page)).toBe(true);
    expect(await prop<boolean>(page, "paused")).toBe(false);
    await page.touchscreen.tap(box.x + 30, box.y + 80);
    await expect.poll(() => idle(page)).toBe(false);
    expect((await part(page, "play-button").boundingBox())!.height).toBeGreaterThanOrEqual(44);
  });
});
