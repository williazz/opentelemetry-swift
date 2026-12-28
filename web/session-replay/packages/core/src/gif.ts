/** One composited frame of a GIF: the whole logical screen as RGBA after this frame was drawn. */
export interface GifFrame {
  rgba: Uint8ClampedArray;
  delayMs: number;
}

export interface Gif {
  width: number;
  height: number;
  frames: GifFrame[];
}

/** Browsers show frames whose delay is 10 ms or less for 100 ms. */
const MIN_DELAY_MS = 10;
const CLAMPED_DELAY_MS = 100;
const MAX_PIXELS = 64 * 1024 * 1024;

/** Whether `bytes` start with a GIF signature. */
export function isGif(bytes: Uint8Array): boolean {
  return bytes.length >= 6 && bytes[0] === 0x47 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x38;
}

/**
 * Decodes a GIF into composited frames, applying each frame's transparency and disposal the way browsers do.
 * Returns `null` for bytes that are not a GIF or whose frames together exceed 64 Mi pixels.
 */
export function decodeGif(bytes: Uint8Array): Gif | null {
  if (!isGif(bytes) || bytes.length < 13) return null;
  let at = 6;
  const u16 = () => {
    const value = bytes[at]! | (bytes[at + 1]! << 8);
    at += 2;
    return value;
  };
  const width = u16();
  const height = u16();
  const screenFlags = bytes[at]!;
  at += 3;
  if (!width || !height) return null;
  let globalTable: Uint8Array | null = null;
  if (screenFlags & 0x80) {
    const size = 3 * (1 << ((screenFlags & 7) + 1));
    globalTable = bytes.subarray(at, at + size);
    at += size;
  }
  const canvas = new Uint8ClampedArray(width * height * 4);
  const frames: GifFrame[] = [];
  let delayMs = 0;
  let transparent = -1;
  let disposal = 0;
  const subBlocks = (): Uint8Array => {
    const parts: Uint8Array[] = [];
    let total = 0;
    while (at < bytes.length) {
      const size = bytes[at++]!;
      if (!size) break;
      parts.push(bytes.subarray(at, at + size));
      total += size;
      at += size;
    }
    const out = new Uint8Array(total);
    let offset = 0;
    for (const part of parts) {
      out.set(part, offset);
      offset += part.length;
    }
    return out;
  };
  while (at < bytes.length) {
    const block = bytes[at++]!;
    if (block === 0x3b) break;
    if (block === 0x21) {
      const label = bytes[at++]!;
      if (label === 0xf9 && bytes[at] === 4) {
        const flags = bytes[at + 1]!;
        disposal = (flags >> 2) & 7;
        const delay = (bytes[at + 2]! | (bytes[at + 3]! << 8)) * 10;
        delayMs = delay <= MIN_DELAY_MS ? CLAMPED_DELAY_MS : delay;
        transparent = flags & 1 ? bytes[at + 4]! : -1;
      }
      subBlocks();
      continue;
    }
    if (block !== 0x2c) return frames.length ? { width, height, frames } : null;
    const left = u16();
    const top = u16();
    const w = u16();
    const h = u16();
    const flags = bytes[at++]!;
    let table = globalTable;
    if (flags & 0x80) {
      const size = 3 * (1 << ((flags & 7) + 1));
      table = bytes.subarray(at, at + size);
      at += size;
    }
    const minCodeSize = bytes[at++]!;
    const indices = lzw(subBlocks(), minCodeSize, w * h);
    if ((frames.length + 1) * width * height > MAX_PIXELS) return null;
    const before = disposal === 3 ? canvas.slice() : null;
    if (table) draw(canvas, width, height, indices, table, left, top, w, h, transparent, (flags & 0x40) !== 0);
    frames.push({ rgba: canvas.slice(), delayMs: delayMs || CLAMPED_DELAY_MS });
    if (disposal === 2) {
      for (let y = Math.max(0, top); y < Math.min(height, top + h); y++) {
        canvas.fill(0, (y * width + Math.max(0, left)) * 4, (y * width + Math.min(width, left + w)) * 4);
      }
    } else if (before) canvas.set(before);
    delayMs = 0;
    transparent = -1;
    disposal = 0;
  }
  return frames.length ? { width, height, frames } : null;
}

function draw(canvas: Uint8ClampedArray, width: number, height: number, indices: Uint8Array, table: Uint8Array,
              left: number, top: number, w: number, h: number, transparent: number, interlaced: boolean): void {
  const rows = interlaced ? interlacedRows(h) : null;
  for (let row = 0; row < h; row++) {
    const y = top + (rows ? rows[row]! : row);
    if (y < 0 || y >= height) continue;
    for (let column = 0; column < w; column++) {
      const x = left + column;
      if (x < 0 || x >= width) continue;
      const index = indices[row * w + column]!;
      if (index === transparent || index * 3 + 2 >= table.length) continue;
      const out = (y * width + x) * 4;
      canvas[out] = table[index * 3]!;
      canvas[out + 1] = table[index * 3 + 1]!;
      canvas[out + 2] = table[index * 3 + 2]!;
      canvas[out + 3] = 255;
    }
  }
}

/** The image row each stored row of an interlaced image lands on. */
function interlacedRows(h: number): number[] {
  const rows: number[] = [];
  for (const [start, step] of [[0, 8], [4, 8], [2, 4], [1, 2]] as const) for (let y = start; y < h; y += step) rows.push(y);
  return rows;
}

function lzw(data: Uint8Array, minCodeSize: number, pixels: number): Uint8Array {
  const out = new Uint8Array(pixels);
  if (minCodeSize < 1 || minCodeSize > 11) return out;
  const clear = 1 << minCodeSize;
  const end = clear + 1;
  const prefix = new Int16Array(4096).fill(-1);
  const suffix = new Uint8Array(4096);
  const first = new Uint8Array(4096);
  const lengths = new Uint16Array(4096);
  for (let code = 0; code < clear; code++) {
    suffix[code] = code;
    first[code] = code;
    lengths[code] = 1;
  }
  let size = minCodeSize + 1;
  let next = end + 1;
  let previous = -1;
  let bits = 0;
  let buffer = 0;
  let written = 0;
  let i = 0;
  const emit = (code: number) => {
    const length = lengths[code]!;
    let position = written + length - 1;
    for (let k = code; k >= 0; k = prefix[k]!, position--) if (position < pixels) out[position] = suffix[k]!;
    written += length;
  };
  while (written < pixels) {
    while (bits < size && i < data.length) {
      buffer |= data[i++]! << bits;
      bits += 8;
    }
    if (bits < size) break;
    const code = buffer & ((1 << size) - 1);
    buffer >>>= size;
    bits -= size;
    if (code === clear) {
      size = minCodeSize + 1;
      next = end + 1;
      previous = -1;
      continue;
    }
    if (code === end) break;
    if (previous < 0) {
      if (code >= clear) break;
      emit(code);
      previous = code;
      continue;
    }
    if (code > next) break;
    if (next < 4096) {
      prefix[next] = previous;
      first[next] = first[previous]!;
      suffix[next] = code < next ? first[code]! : first[previous]!;
      lengths[next] = lengths[previous]! + 1;
      next++;
    }
    emit(code);
    previous = code;
    if (next === 1 << size && size < 12) size++;
  }
  return out;
}
