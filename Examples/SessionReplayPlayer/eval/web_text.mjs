// Reads the text recorded web view pages show in the live <otel-session-replay> element, word by word, with each
// word's box on screen, at given session times. The element rebuilds each page as DOM with rrweb, so the words
// and their boxes come from that DOM, as the viewer lays it out.
//
//   node eval/web_text.mjs <logs.jsonl> --embed <dir with otel-session-replay.js> --session <id>
//       --viewport <width>,<height> --times <file with a JSON list of epoch ms> --out <file.json>
//
// Writes {times: [...], words: [[[text, x, y, w, h, sx, sy, sw, sh], ...] per time]} in viewport points: the
// word's box, then the part of it inside the page's own clips (its iframe, overflow-clipped ancestors and the web
// view's box). A word another element of the page covers at its centre is left out. Native wireframes painted over
// the web view are not applied here; score_run.py applies them like any later wireframe.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { createRequire } from "node:module";
import { serve } from "../e2e/live-sync.mjs";

const require = createRequire(import.meta.url);
const { chromium } = require("@playwright/test");

const args = process.argv.slice(2);
const logs = path.resolve(args[0]);
const option = (name) => {
  const i = args.indexOf(`--${name}`);
  return i >= 0 ? args[i + 1] : undefined;
};
const embed = path.resolve(option("embed"));
const sessionId = option("session");
const [width, height] = option("viewport").split(",").map(Number);
const times = JSON.parse(fs.readFileSync(option("times"), "utf8"));
const out = path.resolve(option("out"));

const site = fs.mkdtempSync(path.join(os.tmpdir(), "web-text-"));
for (const file of fs.readdirSync(embed).filter((f) => f.endsWith(".js"))) fs.copyFileSync(path.join(embed, file), path.join(site, file));
fs.copyFileSync(logs, path.join(site, "logs.jsonl"));
fs.writeFileSync(path.join(site, "index.html"), `<!doctype html><meta charset="utf-8">
<style>body{margin:0;background:#000}otel-session-replay{width:${width + 24}px;height:${height + 24}px;
--otel-replay-device-radius:0;--otel-replay-background:#000}</style>
<script type="module" src="otel-session-replay.js"></script>
<otel-session-replay hide-controls src="logs.jsonl" session-id="${sessionId}"></otel-session-replay>
<script type="module">
const el = document.querySelector("otel-session-replay");
el.addEventListener("loadedmetadata", () => { window.replayReady = true; });
window.showAt = async (timeMs) => {
  el.seek((timeMs - window.startMs) / 1000);
  for (let i = 0; i < 3; i++) await new Promise(requestAnimationFrame);
};
</script>`);

function timelineStartMs() {
  const frames = [];
  for (const line of fs.readFileSync(logs, "utf8").split("\n")) {
    if (!line.trim()) continue;
    for (const rl of JSON.parse(line).resourceLogs ?? []) for (const sl of rl.scopeLogs ?? []) for (const r of sl.logRecords ?? []) {
      if (!["session.replay.snapshot", "session.replay.mutation"].includes(r.eventName)) continue;
      const attrs = Object.fromEntries((r.attributes ?? []).map((a) => [a.key, a.value?.stringValue ?? Number(a.value?.intValue)]));
      if (attrs["session.id"] !== sessionId) continue;
      const body = JSON.parse(r.body?.stringValue ?? "{}");
      frames.push({ seq: attrs["session.replay.sequence"], snapshot: r.eventName.endsWith("snapshot"), ts: body.ts });
    }
  }
  frames.sort((a, b) => a.seq - b.seq);
  const first = frames.findIndex((f) => f.snapshot);
  return Math.min(...frames.slice(first).map((f) => f.ts));
}

function collectWords(viewportWidth) {
  const intersect = (a, b) => {
    const x0 = Math.max(a.x, b.x), y0 = Math.max(a.y, b.y);
    const x1 = Math.min(a.x + a.w, b.x + b.w), y1 = Math.min(a.y + a.h, b.y + b.h);
    return x1 > x0 && y1 > y0 ? { x: x0, y: y0, w: x1 - x0, h: y1 - y0 } : null;
  };
  const rect = (r) => ({ x: r.x, y: r.y, w: r.width, h: r.height });
  const root = document.querySelector("otel-session-replay").shadowRoot;
  const canvas = rect(root.querySelector("canvas.view").getBoundingClientRect());
  const perPoint = canvas.w / viewportWidth;
  const words = [];
  for (const box of root.querySelectorAll('.web-layers [part="web-view"]')) {
    if (box.hidden || Number(getComputedStyle(box).opacity) < 0.05) continue;
    const iframe = box.querySelector("iframe");
    const doc = iframe?.contentDocument;
    if (!doc?.body) continue;
    const boxRect = intersect(rect(box.getBoundingClientRect()), canvas);
    if (!boxRect) continue;
    const frameRect = iframe.getBoundingClientRect();
    const scale = iframe.clientWidth ? frameRect.width / iframe.clientWidth : 1;
    const page = { x: 0, y: 0, w: iframe.clientWidth, h: iframe.clientHeight };
    const view = doc.defaultView;
    const clips = new Map();
    const clipOf = (element) => {
      if (!element || element === doc.documentElement) return page;
      if (clips.has(element)) return clips.get(element);
      const style = view.getComputedStyle(element);
      let clip = style.display === "none" || style.visibility === "hidden" || Number(style.opacity) < 0.05 ? null : clipOf(element.parentElement);
      if (clip && element !== doc.body && (style.overflowX !== "visible" || style.overflowY !== "visible")) {
        clip = intersect(clip, rect(element.getBoundingClientRect()));
      }
      clips.set(element, clip);
      return clip;
    };
    const onScreen = (q) => ({ x: frameRect.x + q.x * scale, y: frameRect.y + q.y * scale, w: q.w * scale, h: q.h * scale });
    const toPoints = (q) => [(q.x - canvas.x) / perPoint, (q.y - canvas.y) / perPoint, q.w / perPoint, q.h / perPoint];
    const range = doc.createRange();
    const addWords = (node, owner, clip, shift = { x: 0, y: 0 }) => {
      range.selectNodeContents(node);
      const all = rect(range.getBoundingClientRect());
      if (!intersect({ ...all, x: all.x + shift.x, y: all.y + shift.y }, clip)) return;
      for (const match of node.data.matchAll(/\S+/g)) {
        range.setStart(node, match.index);
        range.setEnd(node, match.index + match[0].length);
        for (const r of range.getClientRects()) {
          const inPage = { ...rect(r), x: r.x + shift.x, y: r.y + shift.y };
          if (!(inPage.w > 0 && inPage.h > 0)) continue;
          const inside = intersect(inPage, clip);
          if (!inside) continue;
          const hit = doc.elementFromPoint(inside.x + inside.w / 2, inside.y + inside.h / 2);
          if (hit && !owner.contains(hit) && !hit.contains(owner)) continue;
          const full = onScreen(inPage);
          const shown = intersect(onScreen(inside), boxRect);
          if (!shown) continue;
          words.push([match[0], ...[...toPoints(full), ...toPoints(shown)].map((v) => Math.round(v * 100) / 100)]);
        }
      }
    };
    const walker = doc.createTreeWalker(doc.body, NodeFilter.SHOW_TEXT);
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      const parent = node.parentElement;
      if (!parent || /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE|TEXTAREA)$/.test(parent.tagName) || !/\S/.test(node.data)) continue;
      const clip = clipOf(parent);
      if (clip) addWords(node, parent, clip);
    }
    // A field's value has no text node; lay it out in a copy of the field's box and style, as the field shows it.
    for (const field of doc.querySelectorAll("textarea, input")) {
      if (field.tagName === "INPUT" && !/^(text|search|email|url|tel|number|)$/.test(field.type)) continue;
      const text = field.value || field.placeholder;
      const clip = text && /\S/.test(text) ? clipOf(field) : null;
      const fieldRect = rect(field.getBoundingClientRect());
      const fieldClip = clip && intersect(clip, fieldRect);
      if (!fieldClip) continue;
      const style = view.getComputedStyle(field);
      const copy = doc.createElement("div");
      for (const name of ["font", "letterSpacing", "wordSpacing", "lineHeight", "textTransform", "textIndent", "textAlign", "direction",
                          "paddingTop", "paddingRight", "paddingBottom", "paddingLeft", "borderTopWidth", "borderRightWidth",
                          "borderBottomWidth", "borderLeftWidth", "boxSizing", "tabSize"]) copy.style[name] = style[name];
      copy.style.cssText += `;position:fixed;left:${fieldRect.x}px;top:${fieldRect.y}px;width:${fieldRect.w}px;visibility:hidden;` +
        `border-style:solid;overflow:hidden;white-space:${field.tagName === "TEXTAREA" ? "pre-wrap" : "pre"};overflow-wrap:break-word;`;
      copy.textContent = text;
      doc.body.append(copy);
      addWords(copy.firstChild, field, fieldClip, { x: -field.scrollLeft, y: -field.scrollTop });
      copy.remove();
    }
  }
  return words;
}

const server = await serve(site);
const browser = await chromium.launch();
try {
  const page = await browser.newPage({ viewport: { width: width + 24, height: height + 24 }, deviceScaleFactor: 1 });
  await page.goto(`${server.url}/index.html`);
  await page.waitForFunction(() => window.replayReady, null, { timeout: 120_000 });
  await page.evaluate((s) => { window.startMs = s; }, timelineStartMs());
  const words = [];
  for (const t of times) {
    await page.evaluate((timeMs) => window.showAt(timeMs), t);
    words.push(await page.evaluate(collectWords, width));
  }
  fs.writeFileSync(out, JSON.stringify({ times, words }));
} finally {
  await browser.close();
  await server.close();
  fs.rmSync(site, { recursive: true, force: true });
}
