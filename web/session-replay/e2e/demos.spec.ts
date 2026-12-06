import { readFileSync } from "node:fs";
import { expect, test, type Page } from "@playwright/test";

const demos: { id: string; title: string }[] = JSON.parse(readFileSync(new URL("../demos/gallery/demos.json", import.meta.url), "utf8"));
const only = process.env.E2E_DEMOS?.split(",");
const GALLERY = process.env.E2E_GALLERY ?? "http://localhost:5173";

const pages = [
  { id: "static-server", title: "Plain HTML", url: "http://localhost:5180/" },
  ...demos.map((d) => ({ id: d.id, title: d.title, url: `${GALLERY}/${d.id}/` })),
].filter((d) => !only || only.includes(d.id));

async function canvasStats(page: Page) {
  return page.locator("[data-testid=replay]").evaluate((el) => {
    const canvas = el.shadowRoot!.querySelector("canvas")!;
    const ctx = canvas.getContext("2d")!;
    const { data } = ctx.getImageData(0, 0, canvas.width, canvas.height);
    let nonWhite = 0;
    let hash = 0;
    for (let i = 0; i < data.length; i += 16) {
      if (data[i]! < 240 || data[i + 1]! < 240 || data[i + 2]! < 240) nonWhite++;
      hash = (hash * 31 + data[i]! + data[i + 1]! * 7 + data[i + 2]! * 13) | 0;
    }
    return { width: canvas.width, height: canvas.height, nonWhite: nonWhite / (data.length / 16), hash };
  });
}

const replay = (page: Page) => page.locator("[data-testid=replay]");
const prop = <T>(page: Page, name: string) => replay(page).evaluate((el, n) => (el as unknown as Record<string, T>)[n], name);

for (const demo of pages) {
  test.describe(demo.title + (demo.id === "static-server" ? " (plain static server)" : ""), () => {
    test("renders frames, seeks, plays and changes speed without console errors", async ({ page }) => {
      const problems: string[] = [];
      page.on("console", (m) => {
        const hydrationTrouble = /hydrat/i.test(m.text()) && (m.type() === "warning" || /mismatch|didn't match|NG05/i.test(m.text()));
        if (m.type() === "error" || hydrationTrouble) problems.push(`${m.type()}: ${m.text()}`);
      });
      page.on("pageerror", (e) => problems.push(`pageerror: ${e.message}`));

      await page.goto(demo.url);
      await expect.poll(() => prop<number>(page, "duration"), { timeout: 30_000 }).toBeGreaterThan(60);
      await expect.poll(async () => (await canvasStats(page)).nonWhite).toBeGreaterThan(0.02);
      const atStart = await canvasStats(page);
      expect(atStart.width).toBeGreaterThan(200);

      const hasControls = (await page.locator("[data-testid=seek]").count()) > 0;
      if (hasControls) await page.locator("[data-testid=seek]").click();
      else await replay(page).evaluate((el) => (el as unknown as { seek(s: number): void }).seek(31.2));
      await expect.poll(() => prop<string>(page, "screen")).toBe("WebViewController");
      expect(await prop<number>(page, "currentTime")).toBeCloseTo(31.2, 1);
      await expect.poll(async () => (await canvasStats(page)).hash).not.toBe(atStart.hash);
      if (hasControls) {
        await expect(page.locator("[data-testid=time]")).toHaveText(/31\.2/);
        await expect(page.locator("[data-testid=screen]")).toHaveText("WebViewController");
      }

      if (hasControls) await page.locator("[data-testid=play]").click();
      else await replay(page).evaluate((el) => (el as unknown as { play(): Promise<void> }).play());
      await expect.poll(() => prop<number>(page, "currentTime")).toBeGreaterThan(32);
      expect(await prop<boolean>(page, "paused")).toBe(false);
      if (hasControls) {
        await expect.poll(async () => Number(await page.locator("[data-testid=time]").textContent())).toBeGreaterThan(32);
        await page.locator("[data-testid=speed]").selectOption("2");
        await expect.poll(() => prop<number>(page, "playbackRate")).toBe(2);
        await page.locator("[data-testid=pause]").click();
        await expect.poll(() => prop<boolean>(page, "paused")).toBe(true);
      }
      expect(problems).toEqual([]);
    });
  });
}

for (const id of ["next", "nuxt", "svelte", "angular"].filter((d) => !only || only.includes(d))) {
  test(`${id} renders the element in server HTML`, async ({ request }) => {
    const response = await request.get(`${GALLERY}/${id}/`);
    expect(response.ok()).toBe(true);
    expect(await response.text()).toMatch(/<otel-session-replay[^>]*data-testid="replay"/);
  });
}

test("pauses in a background tab and resumes when visible", async ({ page }) => {
  test.skip(!!only && !only.includes("static-server"));
  await page.goto("http://localhost:5180/");
  await expect.poll(() => prop<number>(page, "duration")).toBeGreaterThan(60);
  await replay(page).evaluate((el) => (el as unknown as { play(): Promise<void> }).play());
  const hide = (hidden: boolean) =>
    page.evaluate((h) => {
      Object.defineProperty(document, "visibilityState", { configurable: true, get: () => (h ? "hidden" : "visible") });
      document.dispatchEvent(new Event("visibilitychange"));
    }, hidden);
  await hide(true);
  expect(await prop<boolean>(page, "paused")).toBe(true);
  const t = await prop<number>(page, "currentTime");
  await page.waitForTimeout(500);
  expect(await prop<number>(page, "currentTime")).toBe(t);
  await hide(false);
  expect(await prop<boolean>(page, "paused")).toBe(false);
});

test("scales the frame to its container", async ({ page }) => {
  test.skip(!!only && !only.includes("static-server"));
  await page.goto("http://localhost:5180/");
  await expect.poll(() => prop<number>(page, "duration")).toBeGreaterThan(60);
  const size = () => replay(page).evaluate((el) => {
    const c = el.shadowRoot!.querySelector("canvas")!.getBoundingClientRect();
    return [Math.round(c.width), Math.round(c.height)];
  });
  await replay(page).evaluate((el) => ((el as HTMLElement).style.height = "400px"));
  await expect.poll(async () => (await size())[1]).toBeLessThanOrEqual(400);
  const [w1, h1] = await size();
  await replay(page).evaluate((el) => ((el as HTMLElement).style.height = "800px"));
  await expect.poll(async () => (await size())[1]).toBeGreaterThan(h1 + 200);
  const [w2, h2] = await size();
  expect(w1 / h1).toBeCloseTo(w2 / h2, 1);
});
