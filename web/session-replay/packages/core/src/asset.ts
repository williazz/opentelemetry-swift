import { decodeGif } from "./gif.js";
import type { Timeline, WireframeAsset } from "./types.js";

/** An animated image decoded into frames a canvas can draw, each shown for its delay. */
export interface Animation {
  frames: readonly CanvasImageSource[];
  delaysMs: readonly number[];
}

/** Where an animated image's bytes came from: the asset store by hash, or the URL the app loaded. */
export type AnimationOrigin = "store" | "url";

/** Draws `rgba` (`width × height`, unpremultiplied) into something a canvas can draw. */
export type FrameMaker = (rgba: Uint8ClampedArray, width: number, height: number) => CanvasImageSource;

/** The key an animation is held under: its content hash, or its URL when it has none. */
export function animationKey(asset: WireframeAsset): string | undefined {
  return asset.h ?? asset.u;
}

/** Each distinct animated image the timeline shows, once. */
export function timelineAssets(timeline: Pick<Timeline, "frames">): WireframeAsset[] {
  const found = new Map<string, WireframeAsset>();
  for (const frame of timeline.frames) {
    for (const wireframe of frame.wireframes) {
      const key = wireframe.ai && animationKey(wireframe.ai);
      if (key && !found.has(key)) found.set(key, wireframe.ai!);
    }
  }
  return [...found.values()];
}

/**
 * Where to fetch an asset, in order: the store, when `storeTemplate` is given and the asset has a hash (`{h}` in
 * the template becomes the hash), then the http(s) URL the app loaded it from.
 */
export function animationSources(asset: WireframeAsset, storeTemplate?: string): { url: string; origin: AnimationOrigin }[] {
  const sources: { url: string; origin: AnimationOrigin }[] = [];
  if (storeTemplate && asset.h && /^[0-9a-f]{64}$/.test(asset.h)) sources.push({ url: storeTemplate.replaceAll("{h}", asset.h), origin: "store" });
  if (asset.u && /^https?:\/\//i.test(asset.u)) sources.push({ url: asset.u, origin: "url" });
  return sources;
}

/** Decodes animated image bytes; only GIF for now. Returns `null` for anything it can't animate. */
export function decodeAnimation(bytes: Uint8Array, makeFrame: FrameMaker): Animation | null {
  const gif = decodeGif(bytes);
  if (!gif || gif.frames.length < 2) return null;
  return { frames: gif.frames.map((f) => makeFrame(f.rgba, gif.width, gif.height)), delaysMs: gif.frames.map((f) => f.delayMs) };
}

/**
 * Loads `asset` from the first source that answers with bytes that decode, or returns `null` so the player keeps
 * the recorded frame.
 */
export async function loadAnimation(
  asset: WireframeAsset,
  fetchBytes: (url: string) => Promise<Uint8Array>,
  makeFrame: FrameMaker,
  storeTemplate?: string,
): Promise<{ animation: Animation; origin: AnimationOrigin; url: string } | null> {
  for (const source of animationSources(asset, storeTemplate)) {
    try {
      const animation = decodeAnimation(await fetchBytes(source.url), makeFrame);
      if (animation) return { animation, origin: source.origin, url: source.url };
    } catch {
      continue;
    }
  }
  return null;
}

/** The frame shown `elapsedMs` after a loop started, looping forever. */
export function animationFrameIndex(delaysMs: readonly number[], elapsedMs: number): number {
  const total = delaysMs.reduce((sum, delay) => sum + delay, 0);
  if (!(total > 0)) return 0;
  let into = ((elapsedMs % total) + total) % total;
  for (let i = 0; i < delaysMs.length; i++) {
    if (into < delaysMs[i]!) return i;
    into -= delaysMs[i]!;
  }
  return delaysMs.length - 1;
}

/** The frame of `asset` at `nowMs` (epoch milliseconds), phased to the loop start the app recorded. */
export function animationFrameAt(animations: ReadonlyMap<string, Animation>, asset: WireframeAsset, nowMs: number): CanvasImageSource | undefined {
  const key = animationKey(asset);
  const animation = key === undefined ? undefined : animations.get(key);
  if (!animation) return undefined;
  return animation.frames[animationFrameIndex(animation.delaysMs, nowMs - (asset.st ?? 0))];
}
