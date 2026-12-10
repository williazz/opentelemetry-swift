import type { Canvas2D } from "./render.js";
import type { MapCamera, VideoPlayback, Wireframe } from "./types.js";

/** Web Mercator tiles are this many points square at their own zoom. */
export const TILE_POINTS = 256;
const MAX_ZOOM = 19;

/** One map tile: zoom `z`, column `x`, row `y`. */
export interface TileKey {
  z: number;
  x: number;
  y: number;
}

/** Decoded map tiles, looked up synchronously while drawing; a missing tile leaves the background showing. */
export interface MapTileSource {
  tile(z: number, x: number, y: number): CanvasImageSource | undefined;
}

/** Expands a tile URL template's `{z}`, `{x}`, `{y}` and optional `{s}` (subdomain a–c by tile). */
export function tileUrl(template: string, key: TileKey): string {
  const subdomain = "abc"[(key.x + key.y) % 3]!;
  return template.replace("{z}", String(key.z)).replace("{x}", String(key.x)).replace("{y}", String(key.y)).replace("{s}", subdomain);
}

interface MapView {
  /** Tile zoom drawn and the scale from its points to screen points. */
  zoom: number;
  scale: number;
  /** The camera centre in world points at `zoom`. */
  cx: number;
  cy: number;
  headingRad: number;
}

function mapView(camera: MapCamera, width: number): MapView | null {
  if (!camera.c || !camera.span) return null;
  const [lat, lon] = camera.c;
  const lonSpan = camera.span[1];
  if (!(lonSpan > 0) || !Number.isFinite(lat) || !Number.isFinite(lon) || !(width > 0)) return null;
  const exact = Math.log2((width * 360) / (TILE_POINTS * lonSpan));
  const zoom = Math.max(0, Math.min(MAX_ZOOM, Math.round(exact)));
  const world = TILE_POINTS * 2 ** zoom;
  const phi = (Math.max(-85.05, Math.min(85.05, lat)) * Math.PI) / 180;
  return {
    zoom,
    scale: 2 ** (exact - zoom),
    cx: ((lon + 180) / 360) * world,
    cy: ((1 - Math.log(Math.tan(phi) + 1 / Math.cos(phi)) / Math.PI) / 2) * world,
    headingRad: ((camera.hd ?? 0) * Math.PI) / 180,
  };
}

/** The tiles a map wireframe needs, covering its frame at any heading. */
export function tilesFor(wf: Wireframe): TileKey[] {
  if (!wf.mp) return [];
  const [, , w, h] = wf.f;
  const view = mapView(wf.mp, w);
  if (!view) return [];
  const radius = Math.hypot(w, h) / 2 / view.scale;
  const count = 2 ** view.zoom;
  const keys: TileKey[] = [];
  const y0 = Math.max(0, Math.floor((view.cy - radius) / TILE_POINTS));
  const y1 = Math.min(count - 1, Math.floor((view.cy + radius) / TILE_POINTS));
  const x0 = Math.floor((view.cx - radius) / TILE_POINTS);
  const x1 = Math.floor((view.cx + radius) / TILE_POINTS);
  for (let y = y0; y <= y1; y++) for (let x = x0; x <= x1; x++) keys.push({ z: view.zoom, x: ((x % count) + count) % count, y });
  return keys;
}

const LAND = "#f2efe9";
const LAND_DARK = "#2c2c2e";
const IMAGERY = "#736b5c";
const GRID = "rgba(0,0,0,0.06)";

/**
 * Draws a map at the recorded camera: tiles where `tiles` has them, over a plain colour for its type with a
 * grid that moves with the camera, so pans and zooms show without tiles. Pitch is drawn flat. Without a
 * camera it draws only the colour: satellite imagery's average tone for `satellite` and `hybrid`, land otherwise.
 */
export function drawMap(ctx: Canvas2D, wf: Wireframe, tiles: MapTileSource | undefined): void {
  const [x, y, w, h] = wf.f;
  const imagery = wf.mp?.ty === "satellite" || wf.mp?.ty === "hybrid";
  ctx.fillStyle = imagery ? IMAGERY : wf.mp?.dk ? LAND_DARK : LAND;
  ctx.fillRect(x, y, w, h);
  const view = wf.mp && mapView(wf.mp, w);
  if (!view) return;
  ctx.save();
  ctx.beginPath();
  ctx.rect(x, y, w, h);
  ctx.clip();
  ctx.translate(x + w / 2, y + h / 2);
  ctx.rotate(-view.headingRad);
  ctx.scale(view.scale, view.scale);
  const keys = tilesFor(wf);
  const count = 2 ** view.zoom;
  let drawn = 0;
  for (const key of keys) {
    const image = tiles?.tile(key.z, key.x, key.y);
    if (!image) continue;
    let column = key.x;
    const unwrapped = Math.floor(view.cx / TILE_POINTS);
    while (column - unwrapped > count / 2) column -= count;
    while (unwrapped - column > count / 2) column += count;
    ctx.drawImage(image, column * TILE_POINTS - view.cx, key.y * TILE_POINTS - view.cy, TILE_POINTS + 0.5, TILE_POINTS + 0.5);
    drawn++;
  }
  if (drawn < keys.length) {
    const step = TILE_POINTS / 4;
    const radius = Math.hypot(w, h) / 2 / view.scale;
    ctx.strokeStyle = GRID;
    ctx.lineWidth = 1 / view.scale;
    ctx.beginPath();
    for (let gx = Math.floor((view.cx - radius) / step) * step; gx <= view.cx + radius; gx += step) {
      ctx.moveTo(gx - view.cx, -radius);
      ctx.lineTo(gx - view.cx, radius);
    }
    for (let gy = Math.floor((view.cy - radius) / step) * step; gy <= view.cy + radius; gy += step) {
      ctx.moveTo(-radius, gy - view.cy);
      ctx.lineTo(radius, gy - view.cy);
    }
    ctx.stroke();
  }
  ctx.restore();
}

/** The media time a video shows at `nowMs`, in milliseconds, or `undefined` before its media is ready. */
export function videoTimeAt(vd: VideoPlayback, nowMs: number | undefined): number | undefined {
  if (vd.t === undefined) return undefined;
  const elapsed = vd.at !== undefined && nowMs !== undefined && vd.st === "play" ? Math.max(0, nowMs - vd.at) : 0;
  const t = vd.t + elapsed * (vd.r ?? 0);
  return vd.d !== undefined && vd.d > 0 ? Math.min(t, vd.d) : t;
}

function clock(ms: number): string {
  const s = Math.floor(ms / 1000);
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
}

/** Draws a video placeholder: its own background (black by default) and a small label with state and time. */
export function drawVideo(ctx: Canvas2D, wf: Wireframe, background: string, nowMs: number | undefined, font: string): void {
  const [x, y, w, h] = wf.f;
  ctx.fillStyle = background;
  ctx.fillRect(x, y, w, h);
  if (w < 60 || h < 24) return;
  const vd = wf.vd;
  const time = vd && videoTimeAt(vd, nowMs);
  const state = vd ? (vd.st === "play" ? "▶" : vd.st === "wait" ? "…" : "❚❚") : "";
  const text = [wf.lb ?? "video", state, time === undefined ? "" : clock(time)].filter(Boolean).join(" ");
  ctx.fillStyle = "rgba(255,255,255,0.45)";
  ctx.font = `11px ${font}`;
  ctx.textAlign = "left";
  ctx.textBaseline = "bottom";
  ctx.fillText(text, x + 6, y + h - 4);
}

/** Blends two map cameras: the centre linearly, the span geometrically, the heading the short way round. */
export function tweenMapCamera(a: MapCamera, b: MapCamera, p: number): MapCamera {
  if (!a.c || !a.span || !b.c || !b.span) return p < 0.5 ? a : b;
  const lerp = (u: number, v: number) => u + (v - u) * p;
  const geo = (u: number, v: number) => (u > 0 && v > 0 ? Math.exp(lerp(Math.log(u), Math.log(v))) : lerp(u, v));
  let dh = (b.hd ?? 0) - (a.hd ?? 0);
  if (dh > 180) dh -= 360;
  if (dh < -180) dh += 360;
  const out: MapCamera = {
    ...(p < 0.5 ? a : b),
    c: [lerp(a.c[0], b.c[0]), lerp(a.c[1], b.c[1])],
    span: [geo(a.span[0], b.span[0]), geo(a.span[1], b.span[1])],
  };
  const hd = (a.hd ?? 0) + dh * p;
  if (hd !== 0) out.hd = ((hd % 360) + 360) % 360;
  else delete out.hd;
  const pt = lerp(a.pt ?? 0, b.pt ?? 0);
  if (pt !== 0) out.pt = pt;
  else delete out.pt;
  return out;
}
