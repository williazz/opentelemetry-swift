import type { Animator } from "./animation.js";
import { animationFrameAt, type Animation } from "./asset.js";
import { drawMap, drawVideo, type MapTileSource } from "./surfaces.js";
import { touchesNear } from "./timeline.js";
import { playbackStateAt, type PlaybackState } from "./tween.js";
import type { Timeline, Touch, Wireframe, WireframeGradient, WireframePath, WireframeText } from "./types.js";

/** The subset of `CanvasRenderingContext2D` the renderer draws with, so Node canvases work too. */
export type Canvas2D = Pick<
  CanvasRenderingContext2D,
  | "save" | "restore" | "scale" | "translate" | "rotate" | "beginPath" | "closePath" | "moveTo" | "lineTo" | "arc" | "arcTo"
  | "rect" | "clip" | "fill" | "stroke" | "fillRect" | "strokeRect" | "clearRect" | "fillText" | "measureText" | "drawImage"
  | "fillStyle" | "strokeStyle" | "lineWidth" | "globalAlpha" | "font" | "textAlign" | "textBaseline"
  | "createLinearGradient" | "createRadialGradient" | "createConicGradient" | "bezierCurveTo" | "quadraticCurveTo" | "setLineDash"
>;

export interface RenderOptions {
  /** Device pixels per screen point. Default `1`. */
  scale?: number;
  /** Decoded images by resource id; wireframes whose image is missing draw a placeholder. */
  images?: ReadonlyMap<string, CanvasImageSource>;
  /** Touches to mark, with `nowMs` to age them. */
  touches?: readonly Touch[];
  nowMs?: number;
  /** How long a touch mark stays, in milliseconds. Default `700`. */
  touchMs?: number;
  /** Outline every wireframe, for debugging. */
  outlines?: boolean;
  /** Colour of the touch marks. Default Okabe–Ito blue, `#0072B2`. */
  touchColor?: string;
  /**
   * Draws only the wireframes from index `from` up to `to` in paint order, for a layer that sits between web views.
   * A layer that doesn't start at 0 leaves the canvas transparent instead of white, and only the topmost layer,
   * the one reaching the last wireframe, draws touches.
   */
  range?: [from: number, to: number];
  /** Decoded animated images by `animationKey`; an image showing one draws its frame at `nowMs` instead of `im`. */
  animations?: ReadonlyMap<string, Animation>;
  /** Map tiles for `map` placeholders that carry a camera; without them a camera-aligned grid is drawn. */
  mapTiles?: MapTileSource;
}

/** What drawing a wireframe may need beyond the wireframe itself. */
export interface DrawContext {
  /** Epoch milliseconds being drawn, which advances a playing video's time. */
  nowMs?: number;
  mapTiles?: MapTileSource;
  /** Decoded animated images by `animationKey`; an image showing one draws its frame at `nowMs` instead of `im`. */
  animations?: ReadonlyMap<string, Animation>;
}

/** Labels of GPU-drawn content; a placeholder for one fills with its recorded background when it has one. */
const SURFACE_LABELS = new Set(["metal", "opengl", "video", "scene", "sprite", "reality", "camera", "map"]);

export const DEFAULT_TOUCH_MS = 700;

const FONT = '-apple-system, "SF Pro Text", "Helvetica Neue", Inter, Helvetica, Arial, sans-serif';
const FAMILIES: Record<NonNullable<WireframeText["ff"]>, string> = {
  serif: 'ui-serif, "New York", Georgia, "Times New Roman", serif',
  mono: 'ui-monospace, "SF Mono", Menlo, Consolas, monospace',
  rounded: `ui-rounded, "SF Pro Rounded", ${FONT}`,
};

function font(t: WireframeText, size: number): string {
  const weight = t.wt ?? (t.b ? 600 : undefined);
  return `${weight ? `${weight} ` : ""}${size}px ${(t.ff && FAMILIES[t.ff]) || FONT}`;
}

/** Converts `RRGGBB` or `RRGGBBAA` hex into a CSS colour. */
export function cssColor(color: string | undefined, fallback = "transparent"): string {
  if (!color) return fallback;
  if (color.length === 6) return "#" + color;
  if (color.length !== 8) return fallback;
  const a = parseInt(color.slice(6, 8), 16) / 255;
  return `rgba(${parseInt(color.slice(0, 2), 16)},${parseInt(color.slice(2, 4), 16)},${parseInt(color.slice(4, 6), 16)},${a.toFixed(3)})`;
}

function roundRect(ctx: Canvas2D, x: number, y: number, w: number, h: number, r: number | undefined): void {
  const radius = Math.max(0, Math.min(r ?? 0, w / 2, h / 2));
  ctx.beginPath();
  ctx.moveTo(x + radius, y);
  ctx.arcTo(x + w, y, x + w, y + h, radius);
  ctx.arcTo(x + w, y + h, x, y + h, radius);
  ctx.arcTo(x, y + h, x, y, radius);
  ctx.arcTo(x, y, x + w, y, radius);
  ctx.closePath();
}

/**
 * Fills the current path with a `CAGradientLayer`-style gradient over the frame: axial between the unit points,
 * radial as an ellipse centred on the start point reaching the end point, conic about the start point from the
 * direction of the end point.
 */
function fillGradient(ctx: Canvas2D, g: WireframeGradient, x: number, y: number, w: number, h: number): void {
  if (!g.c.length) return;
  const [x0, y0, x1, y1] = g.p ?? [0.5, 0, 0.5, 1];
  const stops = g.c.map((color, i) => [g.l?.[i] ?? (g.c.length > 1 ? i / (g.c.length - 1) : 0), cssColor(color)] as const);
  const sx = x + x0 * w;
  const sy = y + y0 * h;
  const ex = x + x1 * w;
  const ey = y + y1 * h;
  const add = (gradient: CanvasGradient) => {
    for (const [at, color] of stops) gradient.addColorStop(Math.min(1, Math.max(0, at)), color);
    return gradient;
  };
  if (g.ty === "r") {
    const rx = Math.abs(ex - sx);
    const ry = Math.abs(ey - sy);
    const radius = Math.max(rx, ry, 0.5);
    ctx.save();
    ctx.translate(sx, sy);
    ctx.scale((rx || radius) / radius, (ry || radius) / radius);
    ctx.fillStyle = add(ctx.createRadialGradient(0, 0, 0, 0, 0, radius));
    ctx.fill();
    ctx.restore();
    return;
  } else if (g.ty === "c") {
    ctx.fillStyle = add(ctx.createConicGradient(Math.atan2(ey - sy, ex - sx), sx, sy));
  } else {
    ctx.fillStyle = add(ctx.createLinearGradient(sx, sy, ex, ey));
  }
  ctx.fill();
}

/** Traces SVG path data made of absolute `M`, `L`, `Q`, `C` and `Z` commands, offset to (`x`, `y`). */
function tracePath(ctx: Canvas2D, d: string, x: number, y: number): boolean {
  const tokens = d.match(/[MLQCZ]|-?\d*\.?\d+(?:e-?\d+)?/gi);
  if (!tokens) return false;
  ctx.beginPath();
  let i = 0;
  const n = () => Number(tokens[i++]);
  while (i < tokens.length) {
    const command = tokens[i++]!.toUpperCase();
    if (command === "M") ctx.moveTo(x + n(), y + n());
    else if (command === "L") ctx.lineTo(x + n(), y + n());
    else if (command === "Q") {
      const cx = x + n(), cy = y + n();
      ctx.quadraticCurveTo(cx, cy, x + n(), y + n());
    } else if (command === "C") {
      const c1x = x + n(), c1y = y + n(), c2x = x + n(), c2y = y + n();
      ctx.bezierCurveTo(c1x, c1y, c2x, c2y, x + n(), y + n());
    } else if (command === "Z") ctx.closePath();
    else return false;
  }
  return true;
}

function drawPath(ctx: Canvas2D, p: WireframePath, x: number, y: number): void {
  if (!p.d || !tracePath(ctx, p.d, x, y)) return;
  if (p.fc) {
    ctx.fillStyle = cssColor(p.fc);
    (ctx.fill as (rule?: CanvasFillRule) => void).call(ctx, p.eo ? "evenodd" : "nonzero");
  }
  if (p.sc) {
    ctx.strokeStyle = cssColor(p.sc);
    ctx.lineWidth = p.lw ?? 1;
    ctx.setLineDash(p.dp ?? []);
    ctx.stroke();
    ctx.setLineDash([]);
  }
}

function wrap(ctx: Canvas2D, text: string, width: number): string[] {
  const lines: string[] = [];
  const emit = (input: string) => {
    let line = input;
    while (line.length > 1 && ctx.measureText(line).width > width) {
      let cut = line.length - 1;
      while (cut > 1 && ctx.measureText(line.slice(0, cut)).width > width) cut--;
      lines.push(line.slice(0, cut));
      line = line.slice(cut);
    }
    lines.push(line);
  };
  for (const paragraph of text.split("\n")) {
    let line = "";
    for (const word of paragraph.split(/(\s+)/)) {
      const next = line + word;
      if (!line || ctx.measureText(next).width <= width) {
        line = next;
        continue;
      }
      emit(line.trimEnd());
      line = word.trimStart();
    }
    emit(line);
  }
  return lines;
}

function drawText(ctx: Canvas2D, wf: Wireframe, x: number, y: number, w: number, h: number): void {
  const t = wf.t!;
  const size = t.s || 17;
  ctx.font = font(t, size);
  ctx.textBaseline = "middle";
  const lineHeight = size * 1.2;
  if (t.v === undefined) {
    const charWidth = size * 0.5;
    let remaining = (t.m || 0) * charWidth;
    const lines = Math.max(1, Math.min(Math.ceil(remaining / Math.max(1, w)), Math.floor(h / lineHeight) || 1));
    const top = t.top ? y + 4 : y + (h - lines * lineHeight) / 2;
    ctx.fillStyle = "rgba(142,142,147,0.45)";
    for (let i = 0; i < lines; i++) {
      const width = Math.min(w, remaining);
      const left = t.a === "c" ? x + (w - width) / 2 : t.a === "r" ? x + w - width : x;
      roundRect(ctx, left, top + i * lineHeight + lineHeight * 0.2, width, lineHeight * 0.6, 3);
      ctx.fill();
      remaining -= width;
    }
    return;
  }
  ctx.fillStyle = cssColor(t.c, "#000000");
  ctx.textAlign = t.a === "c" ? "center" : t.a === "r" ? "right" : "left";
  const anchor = t.a === "c" ? x + w / 2 : t.a === "r" ? x + w : x;
  if (t.fit && !t.top && (t.ln ?? 1) === 1) {
    drawFittedLine(ctx, t, String(t.v).replace(/\n/g, " "), size, x, y + h / 2, w);
    return;
  }
  const layout = fitText(ctx, t, size, w, h);
  ctx.font = font(t, layout.size);
  const top = t.top ? y : y + (h - layout.lines.length * layout.lineHeight) / 2;
  if (!t.sp?.length) {
    layout.lines.forEach((line, i) => ctx.fillText(line, anchor, top + layout.lineHeight * (i + 0.5)));
    return;
  }
  const flat = String(t.v).replace(/\n/g, " ");
  let offset = 0;
  layout.lines.forEach((line, i) => {
    const y = top + layout.lineHeight * (i + 0.5);
    const at = flat.indexOf(line, offset);
    if (at < 0) {
      ctx.fillText(line, anchor, y);
      return;
    }
    drawColoredLine(ctx, t, line, at, anchor, y);
    offset = at + line.length;
  });
}

const FIT_RANGE = [0.75, 1.33] as const;

/**
 * Draws one line stretched or squeezed to the width the app's font gave it, so its glyphs land where the
 * app's did. A line the viewer's font draws far wider or narrower than the frame keeps its natural width.
 */
function drawFittedLine(ctx: Canvas2D, t: WireframeText, line: string, size: number, x: number, middle: number, w: number): void {
  ctx.font = font(t, size);
  const natural = ctx.measureText(line).width;
  const ratio = natural > 0 ? w / natural : 1;
  const stretch = ratio >= FIT_RANGE[0] && ratio <= FIT_RANGE[1] ? ratio : 1;
  ctx.save();
  ctx.translate(x, middle);
  ctx.scale(stretch, 1);
  ctx.textAlign = "left";
  if (t.sp?.length) drawColoredLine(ctx, { ...t, a: "l" }, line, 0, 0, 0);
  else ctx.fillText(line, 0, 0);
  ctx.restore();
}

/** Draws one laid-out line piece by piece, each in its colour run's colour or the text's own. */
function drawColoredLine(ctx: Canvas2D, t: WireframeText, line: string, start: number, anchor: number, y: number): void {
  const runs = t.sp!;
  const cuts = new Set([0, line.length]);
  for (const [runStart, length] of runs) {
    for (const cut of [runStart - start, runStart + length - start]) if (cut > 0 && cut < line.length) cuts.add(cut);
  }
  const points = [...cuts].sort((a, b) => a - b);
  const width = ctx.measureText(line).width;
  let x = t.a === "c" ? anchor - width / 2 : t.a === "r" ? anchor - width : anchor;
  ctx.textAlign = "left";
  for (let i = 0; i + 1 < points.length; i++) {
    const piece = line.slice(points[i], points[i + 1]);
    const index = start + points[i]!;
    const run = runs.find(([runStart, length]) => index >= runStart && index < runStart + length);
    ctx.fillStyle = run ? cssColor(run[2], "#000000") : cssColor(t.c, "#000000");
    ctx.fillText(piece, x, y);
    x += ctx.measureText(piece).width;
  }
}

const MIN_FONT_SCALE = 0.6;

function layoutText(ctx: Canvas2D, t: WireframeText, size: number, w: number, h: number): { lines: string[]; size: number; lineHeight: number } {
  ctx.font = font(t, size);
  const lineHeight = size * 1.2;
  const maxLines = t.ln === undefined ? 1 : t.ln;
  const oneLine = String(t.v).replace(/\n/g, " ");
  let lines = maxLines === 1 ? [oneLine] : wrap(ctx, String(t.v), w + 1);
  const fit = Math.max(1, Math.floor((h + size * 0.3) / lineHeight));
  const limit = maxLines === 0 ? fit : Math.min(maxLines, fit);
  if (limit === 1 && !t.top) lines = [oneLine];
  return { lines: t.top ? lines : lines.slice(0, limit), size, lineHeight };
}

/**
 * Lays text out in its frame, shrinking the font when the viewer's font draws it larger than the app's did:
 * wider than the frame on one line, or with more lines than the frame is tall. The frame is the app's own
 * layout, so text that spills past it would cover its neighbours. Text with a line limit that still
 * overflows was cut by the app, so it is drawn at its own size and truncated as `tr` says, by default with
 * an ellipsis at the end.
 */
function fitText(ctx: Canvas2D, t: WireframeText, size: number, w: number, h: number): { lines: string[]; size: number; lineHeight: number } {
  const overflows = (layout: { lines: string[]; size: number; lineHeight: number }) =>
    layout.lines.length * layout.lineHeight > h + layout.size * 0.3 ||
    layout.lines.some((line) => ctx.measureText(line).width > w + 1);
  const fitsToFrame = t.ms !== undefined || t.tr !== undefined;
  const floor = t.ms !== undefined ? Math.min(MIN_FONT_SCALE, t.ms) : t.tr !== undefined ? 1 : MIN_FONT_SCALE;
  let layout = layoutText(ctx, t, size, w, h);
  while (overflows(layout) && layout.size * 0.92 >= size * floor) layout = layoutText(ctx, t, layout.size * 0.92, w, h);
  if (!overflows(layout)) return layout;
  if (fitsToFrame) return truncateLayout(ctx, t, layout, w);
  const unshrunk = layoutText(ctx, t, size, w, h);
  return t.ln === 0 ? unshrunk : truncateLayout(ctx, t, unshrunk, w);
}

/**
 * Cuts a layout's last line to the frame's width as the app's truncation mode does: an ellipsis at the end
 * (default), the start or the middle, or a hard clip.
 */
function truncateLayout(ctx: Canvas2D, t: WireframeText, layout: { lines: string[]; size: number; lineHeight: number }, w: number) {
  ctx.font = font(t, layout.size);
  const fits = (line: string) => ctx.measureText(line).width <= w + 1;
  const lines = layout.lines.slice();
  const last = lines.length - 1;
  const full = last === 0 ? lines[0]! : lines[last]!;
  if (fits(full)) return layout;
  const cut = (keep: number): string => {
    if (t.tr === "c") return full.slice(0, keep);
    if (t.tr === "h") return "…" + full.slice(full.length - keep);
    if (t.tr === "m") return full.slice(0, Math.ceil(keep / 2)) + "…" + full.slice(full.length - Math.floor(keep / 2));
    return full.slice(0, keep).trimEnd() + "…";
  };
  let low = 0;
  let high = full.length;
  while (low < high) {
    const mid = Math.ceil((low + high) / 2);
    if (fits(cut(mid))) low = mid;
    else high = mid - 1;
  }
  lines[last] = cut(low);
  return { ...layout, lines };
}

function drawImage(ctx: Canvas2D, image: CanvasImageSource, x: number, y: number, w: number, h: number, mode: string | undefined): void {
  const size = image as { width: number; height: number };
  const iw = size.width;
  const ih = size.height;
  if ((mode !== "fill" && mode !== "fit") || !iw || !ih) {
    ctx.drawImage(image, x, y, w, h);
    return;
  }
  const scale = mode === "fill" ? Math.max(w / iw, h / ih) : Math.min(w / iw, h / ih);
  const dw = iw * scale;
  const dh = ih * scale;
  ctx.save();
  ctx.beginPath();
  ctx.rect(x, y, w, h);
  ctx.clip();
  ctx.drawImage(image, x + (w - dw) / 2, y + (h - dh) / 2, dw, dh);
  ctx.restore();
}

function placeholder(ctx: Canvas2D, x: number, y: number, w: number, h: number, fill: string, label: string | null, cross: boolean): void {
  ctx.fillStyle = fill;
  ctx.fillRect(x, y, w, h);
  if (cross) {
    ctx.strokeStyle = "rgba(0,0,0,0.12)";
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(x, y);
    ctx.lineTo(x + w, y + h);
    ctx.moveTo(x + w, y);
    ctx.lineTo(x, y + h);
    ctx.stroke();
  }
  if (label && w > 40 && h > 16) {
    ctx.fillStyle = "#6e6e73";
    ctx.font = `13px ${FONT}`;
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.fillText(label, x + w / 2, y + h / 2);
  }
}

function opaqueGradient(g: WireframeGradient): boolean {
  return g.c.length > 0 && g.c.every((color) => color.length === 6);
}

/** Draws one wireframe in screen points. */
export function drawWireframe(ctx: Canvas2D, wf: Wireframe, images?: ReadonlyMap<string, CanvasImageSource>, context: DrawContext = {}): void {
  const [x, y, w, h] = wf.f;
  if (!(w > 0 && h > 0)) return;
  const opacity = wf.op ?? 1;
  if (opacity <= 0.001) return;
  ctx.save();
  if (wf.cl) {
    ctx.beginPath();
    ctx.rect(wf.cl[0], wf.cl[1], wf.cl[2], wf.cl[3]);
    ctx.clip();
  }
  if (wf.cp && tracePath(ctx, wf.cp.d, wf.cp.o[0], wf.cp.o[1])) {
    (ctx.clip as (rule?: CanvasFillRule) => void).call(ctx, wf.cp.eo ? "evenodd" : "nonzero");
  }
  if (wf.rot) {
    ctx.translate(x + w / 2, y + h / 2);
    ctx.rotate(wf.rot);
    ctx.translate(-(x + w / 2), -(y + h / 2));
  }
  ctx.globalAlpha = opacity;
  if (wf.k === "s" && wf.pa?.d) {
    drawPath(ctx, wf.pa, x, y);
  } else if (wf.k === "s") {
    if (wf.bg && !(wf.gr && opaqueGradient(wf.gr))) {
      ctx.fillStyle = cssColor(wf.bg);
      roundRect(ctx, x, y, w, h, wf.cr);
      ctx.fill();
    }
    if (wf.gr) {
      roundRect(ctx, x, y, w, h, wf.cr);
      fillGradient(ctx, wf.gr, x, y, w, h);
    }
    if (wf.bw && wf.bc) {
      ctx.strokeStyle = cssColor(wf.bc);
      ctx.lineWidth = wf.bw;
      roundRect(ctx, x, y, w, h, wf.cr);
      ctx.stroke();
    }
  } else if (wf.k === "t" && wf.t) {
    if (wf.bg) {
      ctx.fillStyle = cssColor(wf.bg);
      ctx.fillRect(x, y, w, h);
    }
    drawText(ctx, wf, x, y, w, h);
  } else if (wf.k === "i") {
    const animationFrame = wf.ai && context.animations?.size && context.nowMs !== undefined
      ? animationFrameAt(context.animations, wf.ai, context.nowMs) : undefined;
    const image = animationFrame ?? (wf.im ? images?.get(wf.im) : undefined);
    if (image) drawImage(ctx, image, x, y, w, h, wf.lb);
    else if (wf.lb === "icon") {
      ctx.fillStyle = cssColor(wf.bg, "#8e8e93");
      roundRect(ctx, x + w * 0.15, y + h * 0.15, w * 0.7, h * 0.7, Math.min(w, h) * 0.2);
      ctx.fill();
    } else placeholder(ctx, x, y, w, h, "#e5e5ea", null, true);
  } else if (wf.k === "p") {
    if (wf.mp || wf.lb === "map") drawMap(ctx, wf, context.mapTiles);
    else if (wf.vd || wf.lb === "video") drawVideo(ctx, wf, cssColor(wf.bg, "#000000"), context.nowMs, FONT);
    else if (wf.lb && SURFACE_LABELS.has(wf.lb)) {
      if (wf.bg) placeholder(ctx, x, y, w, h, cssColor(wf.bg), wf.lb, false);
    } else placeholder(ctx, x, y, w, h, "#e5e5ea", wf.lb || "hidden", true);
  } else if (wf.k === "k") {
    placeholder(ctx, x, y, w, h, cssColor(wf.bg, "#d1d4db"), "keyboard", false);
  }
  ctx.restore();
}

/** Marks touches as rings that grow and fade over `touchMs`. */
export function drawTouches(ctx: Canvas2D, touches: readonly Touch[], nowMs: number, touchMs = DEFAULT_TOUCH_MS, color = "#0072B2"): void {
  for (const t of touches) {
    const age = nowMs - t.timeMs;
    if (age < 0 || age > touchMs) continue;
    const p = age / touchMs;
    ctx.save();
    ctx.globalAlpha = 1 - p;
    ctx.beginPath();
    ctx.arc(t.x, t.y, 12 + 14 * p, 0, Math.PI * 2);
    ctx.fillStyle = color;
    ctx.globalAlpha = 0.3 * (1 - p);
    ctx.fill();
    ctx.globalAlpha = 1 - p;
    ctx.strokeStyle = color;
    ctx.lineWidth = 2.5;
    ctx.stroke();
    ctx.restore();
  }
}

/** Draws a playback state, scaled by `options.scale`, from the canvas origin. */
export function renderState(ctx: Canvas2D, state: Pick<PlaybackState, "viewport" | "wireframes">, options: RenderOptions = {}): void {
  const scale = options.scale ?? 1;
  const vp = state.viewport;
  const [from, to] = options.range ?? [0, state.wireframes.length];
  const wireframes = options.range ? state.wireframes.slice(from, to) : state.wireframes;
  ctx.save();
  ctx.scale(scale, scale);
  if (from <= 0) {
    ctx.fillStyle = "#ffffff";
    ctx.fillRect(0, 0, vp.width, vp.height);
  }
  ctx.beginPath();
  ctx.rect(0, 0, vp.width, vp.height);
  ctx.clip();
  const context: DrawContext = { nowMs: options.nowMs, mapTiles: options.mapTiles, animations: options.animations };
  for (const wf of wireframes) drawWireframe(ctx, wf, options.images, context);
  if (options.outlines) {
    ctx.strokeStyle = "rgba(213,94,0,0.6)";
    ctx.lineWidth = 0.5;
    for (const wf of wireframes) ctx.strokeRect(wf.f[0], wf.f[1], wf.f[2], wf.f[3]);
  }
  if (options.touches?.length && options.nowMs !== undefined && to >= state.wireframes.length) {
    drawTouches(ctx, options.touches, options.nowMs, options.touchMs, options.touchColor);
  }
  ctx.restore();
}

export interface RenderAtOptions {
  /** Device pixels per screen point. Default `1`. */
  scale?: number;
  /** Decoded images by resource id. */
  images?: ReadonlyMap<string, CanvasImageSource>;
  /** Map tiles for `map` placeholders that carry a camera. */
  mapTiles?: MapTileSource;
  /** Longest tween between frames, in milliseconds; `0` steps. Default `DEFAULT_MAX_TWEEN_MS` (450). */
  tweenMs?: number;
  /** Animators run after tweening. Default `[declaredAnimator]`. */
  animators?: readonly Animator[];
  /** Draw touch marks. Default `true`. */
  touches?: boolean;
  outlines?: boolean;
  /** Decoded animated images by `animationKey`. */
  animations?: ReadonlyMap<string, Animation>;
}

/**
 * Draws exactly what `<otel-session-replay>` shows at `timeMs` (epoch milliseconds): the tweened state with
 * declared animations and touch marks, from the canvas origin, at `viewport × scale` pixels. It depends only
 * on its arguments, never on a clock or animation frame, so the same call gives the same pixels in a browser
 * and in Node. Returns the state drawn, or `null` when the timeline has no frames.
 */
export function renderAt(ctx: Canvas2D, timeline: Timeline, timeMs: number, options: RenderAtOptions = {}): PlaybackState | null {
  const state = playbackStateAt(timeline, timeMs, { maxTweenMs: options.tweenMs, animators: options.animators });
  if (!state) return null;
  renderState(ctx, state, {
    scale: options.scale,
    images: options.images,
    mapTiles: options.mapTiles,
    touches: options.touches === false ? [] : touchesNear(timeline, timeMs, DEFAULT_TOUCH_MS),
    nowMs: timeMs,
    outlines: options.outlines,
    animations: options.animations,
  });
  return state;
}
