// The sync fixture's colour code: record k fills the screen with colourAt(k). Any two codes up to 60
// records apart differ by at least 100 in summed channel distance, far beyond what VP9 or scaling
// shifts a flat colour, so one pixel block names the record.
export const STEP_MS = 100;

export function colourAt(k) {
  return [(40 + k * 29) % 256, (90 + k * 33) % 256, (150 + k * 41) % 256];
}

/** The k in [from, to] whose colour is nearest `rgb`, or null when none is within `tolerance`. */
export function nearestCode(rgb, from, to, tolerance = 45) {
  let best = null, bestD = Infinity;
  for (let k = Math.max(0, from); k <= to; k++) {
    const c = colourAt(k);
    const d = Math.abs(c[0] - rgb[0]) + Math.abs(c[1] - rgb[1]) + Math.abs(c[2] - rgb[2]);
    if (d < bestD) { bestD = d; best = k; }
  }
  return bestD <= tolerance ? best : null;
}
