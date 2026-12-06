function lerp(a: number, b: number, p: number): number {
  return a + (b - a) * p;
}

function rgba(hex: string): [number, number, number, number] | undefined {
  if (hex.length !== 6 && hex.length !== 8) return undefined;
  const n = parseInt(hex, 16);
  if (Number.isNaN(n)) return undefined;
  if (hex.length === 6) return [(n >>> 16) & 255, (n >>> 8) & 255, n & 255, 255];
  return [(n >>> 24) & 255, (n >>> 16) & 255, (n >>> 8) & 255, n & 255];
}

const hex2 = (v: number) => Math.round(Math.min(255, Math.max(0, v))).toString(16).padStart(2, "0");

/** Blends two colours given as `RRGGBB` or `RRGGBBAA` hex; a missing colour is the other one, transparent. */
export function lerpColor(a: string | undefined, b: string | undefined, p: number): string | undefined {
  if (a === b) return a;
  const ca = a ? rgba(a) : undefined;
  const cb = b ? rgba(b) : undefined;
  if (!ca && !cb) return p < 0.5 ? a : b;
  const from = ca ?? [cb![0], cb![1], cb![2], 0];
  const to = cb ?? [ca![0], ca![1], ca![2], 0];
  return hex2(lerp(from[0], to[0], p)) + hex2(lerp(from[1], to[1], p)) + hex2(lerp(from[2], to[2], p)) + hex2(lerp(from[3], to[3], p));
}


/**
 * Shifts `base` by the change from `from` to `to`, channel by channel and clamped, for colours given as
 * `RRGGBB` or `RRGGBBAA` hex; a missing `base` starts from `from`.
 */
export function shiftColor(base: string | undefined, from: string, to: string): string | undefined {
  const cf = rgba(from);
  const ct = rgba(to);
  const cb = base ? rgba(base) : cf;
  if (!cf || !ct || !cb) return base;
  return hex2(cb[0] + ct[0] - cf[0]) + hex2(cb[1] + ct[1] - cf[1]) + hex2(cb[2] + ct[2] - cf[2]) + hex2(cb[3] + ct[3] - cf[3]);
}
