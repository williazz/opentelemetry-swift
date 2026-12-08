// node side-by-side.mjs <run_dir> <k> <out.png> [scale]: live | replay | diff, downscaled.
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { PNG } from 'pngjs';
import pixelmatch from 'pixelmatch';

const [dir, k, out, scaleArg] = process.argv.slice(2);
const name = `${String(k).padStart(2, '0')}.png`;
const live = PNG.sync.read(readFileSync(join(dir, 'live', name)));
const replay = PNG.sync.read(readFileSync(join(dir, 'replay', name)));
const { width: w, height: h } = live;
const diff = new PNG({ width: w, height: h });
pixelmatch(live.data, replay.data, diff.data, w, h, { threshold: 0.1, includeAA: false });
const scale = Number(scaleArg || 2);
const ow = Math.floor(w / scale), oh = Math.floor(h / scale);
const sheet = new PNG({ width: ow * 3 + 8, height: oh });
sheet.data.fill(255);
[live, replay, diff].forEach((img, col) => {
  for (let y = 0; y < oh; y++) for (let x = 0; x < ow; x++) {
    const s = ((y * scale) * w + x * scale) * 4;
    const d = (y * sheet.width + col * (ow + 4) + x) * 4;
    for (let c = 0; c < 4; c++) sheet.data[d + c] = img.data[s + c];
  }
});
writeFileSync(out, PNG.sync.write(sheet));
