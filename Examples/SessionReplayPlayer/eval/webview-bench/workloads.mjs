// Scripted 30 s workloads. Scroll offsets are shared across pages; taps and typing are per page.
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Mobile WebKit has no wheel input, so scrolls step the scroller under the viewport centre.
export async function scroll(page, dy, steps = 8) {
  await page.evaluate(async ({ dy, steps }) => {
    let el = document.elementFromPoint(220, 600);
    while (el && el.shadowRoot && el.shadowRoot.elementFromPoint(220, 600) && el.shadowRoot.elementFromPoint(220, 600) !== el) {
      el = el.shadowRoot.elementFromPoint(220, 600);
    }
    const scrollable = (node) => {
      const style = getComputedStyle(node);
      return /(auto|scroll)/.test(style.overflowY) && node.scrollHeight > node.clientHeight + 1;
    };
    while (el && el.nodeType === 1 && !scrollable(el)) el = el.parentElement || el.getRootNode().host || null;
    const target = el && el.nodeType === 1 && el !== document.documentElement && el !== document.body ? el : null;
    for (let i = 0; i < steps; i++) {
      if (target) target.scrollBy(0, dy / steps);
      else window.scrollBy(0, dy / steps);
      await new Promise((r) => setTimeout(r, 40));
    }
  }, { dy, steps });
}

const scrolls = (tap, type) => [
  { at: 3000, do: (p) => scroll(p, 600) },
  { at: 6000, do: (p) => scroll(p, 1500) },
  { at: 9000, do: (p) => scroll(p, -900) },
  { at: 12000, do: tap },
  { at: 16500, do: (p) => scroll(p, 400) },
  { at: 19500, do: type || (async () => {}) },
  { at: 24000, do: (p) => scroll(p, 2500) },
  { at: 27000, do: (p) => scroll(p, -1200) },
];

const typeInto = (selector, text) => async (page) => {
  const field = page.locator(selector).first();
  await field.scrollIntoViewIfNeeded({ timeout: 2000 });
  await field.tap({ timeout: 2000 });
  await field.pressSequentially(text, { delay: 80, timeout: 4000 });
};
const tapOn = (selector) => async (page) => {
  await page.locator(selector).first().tap({ timeout: 3000 });
};

const openVoyagerPost = async (page) => {
  const point = await page.evaluate(() => {
    for (const item of document.querySelectorAll('ion-item')) {
      const box = item.getBoundingClientRect();
      if (box.top < 80 || box.top > 600 || box.height < 60) continue;
      const title = [...item.querySelectorAll('*')].find((el) => /title/i.test(String(el.className)) && el.getBoundingClientRect().height > 0);
      const target = (title || item).getBoundingClientRect();
      return { x: target.left + Math.min(60, target.width / 2), y: target.top + Math.min(12, target.height / 2) };
    }
    return null;
  });
  if (!point) throw new Error('no post in view');
  await page.touchscreen.tap(point.x, point.y);
};

export const PAGES = {
  stress: {
    url: 'http://127.0.0.1:8701/stress.html',
    steps: scrolls(async (page) => {
      await page.evaluate(() => window.scrollTo(0, 0));
      await tapOn('#more summary')(page);
    }, typeInto('#name', 'session replay')),
  },
  voyager: {
    url: 'https://vger.app/posts/lemmy.zip/all',
    steps: scrolls(openVoyagerPost),
  },
  wikipedia: {
    url: 'https://en.m.wikipedia.org/wiki/World_Wide_Web',
    steps: scrolls(tapOn('button.mf-collapsible-toggle >> visible=true')),
  },
  hackernews: {
    url: 'https://news.ycombinator.com/',
    steps: scrolls(async () => {}, typeInto('input[name=q]', 'session replay')),
  },
  mdn: {
    url: 'https://developer.mozilla.org/en-US/docs/Web/API/MutationObserver',
    steps: scrolls(tapOn('summary >> visible=true')),
  },
  github: {
    url: 'https://github.com/rrweb-io/rrweb',
    steps: scrolls(async (page) => { await page.getByRole('button', { name: 'Code', exact: true }).first().tap({ timeout: 3000 }); }),
  },
};
