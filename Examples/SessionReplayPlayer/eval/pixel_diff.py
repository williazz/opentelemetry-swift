"""Pixel differences between a recording frame and a replay frame, after pixelmatch.

`mismatch` follows pixelmatch 5 (https://github.com/mapbox/pixelmatch/blob/v5.3.0/index.js): a pixel
differs when its YIQ colour distance exceeds `threshold` (0.1 by default, of the largest possible
distance), unless either image shows it as an anti-aliased edge. Both images are opaque RGB arrays of
the same shape, as uint8.
"""
from __future__ import annotations

import numpy as np

MAX_YIQ_DELTA: float = 35215.0
NEIGHBOURS: tuple[tuple[int, int], ...] = tuple((dx, dy) for dx in (-1, 0, 1) for dy in (-1, 0, 1) if dx or dy)


def _yiq(rgb: np.ndarray) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    y = r * 0.29889531 + g * 0.58662247 + b * 0.11448223
    i = r * 0.59597799 - g * 0.27417610 - b * 0.32180189
    q = r * 0.21147017 - g * 0.52261711 + b * 0.31114694
    return y, i, q


def _packed(rgb: np.ndarray) -> np.ndarray:
    """RGB packed into one int per pixel, padded by one pixel of -1."""
    packed = (rgb[..., 0].astype(np.int32) << 16) | (rgb[..., 1].astype(np.int32) << 8) | rgb[..., 2].astype(np.int32)
    return np.pad(packed, 1, constant_values=-1)


def _on_edge(ys: np.ndarray, xs: np.ndarray, h: int, w: int) -> np.ndarray:
    return ((ys == 0) | (ys == h - 1) | (xs == 0) | (xs == w - 1)).astype(np.int8)


def _many_siblings(packed: np.ndarray, ys: np.ndarray, xs: np.ndarray, h: int, w: int) -> np.ndarray:
    """Whether each pixel has more than two identical neighbours, counting the image edge as one."""
    centre = packed[ys + 1, xs + 1]
    count = _on_edge(ys, xs, h, w)
    for dx, dy in NEIGHBOURS:
        count = count + (packed[ys + 1 + dy, xs + 1 + dx] == centre)
    return count > 2


def _antialiased(y: np.ndarray, packed: np.ndarray, other_packed: np.ndarray, ys: np.ndarray, xs: np.ndarray) -> np.ndarray:
    """pixelmatch's antialiased() for the pixels (ys, xs) of one image (y, padded with NaN)."""
    h, w = y.shape[0] - 2, y.shape[1] - 2
    centre = y[ys + 1, xs + 1]
    zeroes = _on_edge(ys, xs, h, w).astype(np.int16)
    lowest = np.zeros(len(ys), dtype=np.float32)
    highest = np.zeros(len(ys), dtype=np.float32)
    lowest_at = np.zeros(len(ys), dtype=np.int8)
    highest_at = np.zeros(len(ys), dtype=np.int8)
    for k, (dx, dy) in enumerate(NEIGHBOURS):
        neighbour = y[ys + 1 + dy, xs + 1 + dx]
        delta = centre - neighbour
        inside = ~np.isnan(neighbour)
        zeroes += inside & (delta == 0)
        lower = inside & (delta < lowest)
        higher = inside & (delta > highest)
        lowest = np.where(lower, delta, lowest)
        lowest_at = np.where(lower, k, lowest_at)
        highest = np.where(higher, delta, highest)
        highest_at = np.where(higher, k, highest_at)
    result = np.zeros(len(ys), dtype=bool)
    keep = (zeroes <= 2) & (lowest != 0) & (highest != 0)
    ys, xs = ys[keep], xs[keep]
    offsets = np.array(NEIGHBOURS)
    for at in (lowest_at[keep], highest_at[keep]):
        ny, nx = ys + offsets[at, 1], xs + offsets[at, 0]
        result[keep] |= _many_siblings(packed, ny, nx, h, w) & _many_siblings(other_packed, ny, nx, h, w)
    return result


def mismatch(a: np.ndarray, b: np.ndarray, threshold: float = 0.1) -> np.ndarray:
    """A boolean map of the pixels pixelmatch counts as different."""
    fa, fb = a.astype(np.float32), b.astype(np.float32)
    ya, ia, qa = _yiq(fa)
    yb, ib, qb = _yiq(fb)
    delta = 0.5053 * (ya - yb) ** 2 + 0.299 * (ia - ib) ** 2 + 0.1957 * (qa - qb) ** 2
    over = delta > MAX_YIQ_DELTA * threshold * threshold
    if not over.any():
        return over
    ys, xs = np.nonzero(over)
    packed_a, packed_b = _packed(a), _packed(b)
    padded_a, padded_b = np.pad(ya, 1, constant_values=np.nan), np.pad(yb, 1, constant_values=np.nan)
    aliased = _antialiased(padded_a, packed_a, packed_b, ys, xs) | _antialiased(padded_b, packed_b, packed_a, ys, xs)
    over[ys[aliased], xs[aliased]] = False
    return over


def scores(a: np.ndarray, b: np.ndarray, region: np.ndarray | None = None, threshold: float = 0.1,
           text: np.ndarray | None = None) -> dict[str, float | None]:
    """Share of differing pixels and mean absolute RGB error (0–255), over the whole frame and over `region`.

    With `text`, a mask of the recording's text, also the share of differing pixels outside it
    (`pixel_diff_nontext`) and the share of the frame it masks (`text_share`).
    """
    differs = mismatch(a, b, threshold)
    error = np.abs(a.astype(np.int16) - b.astype(np.int16)).mean(axis=2)
    out: dict[str, float | None] = {"pixel_diff": float(differs.mean()), "mae_rgb": float(error.mean()),
                                    "pixel_diff_boxes": None, "mae_rgb_boxes": None}
    if region is not None and region.any():
        out["pixel_diff_boxes"] = float(differs[region].mean())
        out["mae_rgb_boxes"] = float(error[region].mean())
    if text is not None:
        out["text_share"] = float(text.mean())
        out["pixel_diff_nontext"] = float(differs[~text].mean()) if not text.all() else None
    return out
