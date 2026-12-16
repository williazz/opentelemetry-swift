"""Pure scoring functions for the replay-fidelity harness: boxes, tokens, screen labels,
alignment, change events and order statistics. No file or video IO lives here."""

from __future__ import annotations

import bisect
import math
import re
import statistics
from collections.abc import Callable, Iterable, Sequence
from dataclasses import dataclass, field
from difflib import SequenceMatcher
from typing import Any

import numpy as np

Box = tuple[float, float, float, float]
"""x, y, width, height in points."""

FUZZY_RATIO: float = 0.8
IOU_MATCH: float = 0.5
MIN_TOKEN_LENGTH: int = 3


def box_area(box: Box) -> float:
    return max(0.0, box[2]) * max(0.0, box[3])


def intersect_box(a: Box, b: Box) -> Box | None:
    x0, y0 = max(a[0], b[0]), max(a[1], b[1])
    x1, y1 = min(a[0] + a[2], b[0] + b[2]), min(a[1] + a[3], b[1] + b[3])
    return (x0, y0, x1 - x0, y1 - y0) if x1 > x0 and y1 > y0 else None


def iou(a: Box, b: Box) -> float:
    overlap = intersect_box(a, b)
    if overlap is None:
        return 0.0
    inter = box_area(overlap)
    return inter / (box_area(a) + box_area(b) - inter)


def iou_matrix(a: Sequence[Box], b: Sequence[Box]) -> np.ndarray:
    """Pairwise IoU, shape (len(a), len(b))."""
    if not len(a) or not len(b):
        return np.zeros((len(a), len(b)))
    p, q = np.asarray(a, float), np.asarray(b, float)
    ax0, ay0, ax1, ay1 = p[:, 0:1], p[:, 1:2], p[:, 0:1] + p[:, 2:3], p[:, 1:2] + p[:, 3:4]
    bx0, by0, bx1, by1 = q[:, 0], q[:, 1], q[:, 0] + q[:, 2], q[:, 1] + q[:, 3]
    inter = np.clip(np.minimum(ax1, bx1) - np.maximum(ax0, bx0), 0, None) * \
        np.clip(np.minimum(ay1, by1) - np.maximum(ay0, by0), 0, None)
    union = (p[:, 2:3] * p[:, 3:4]) + (q[:, 2] * q[:, 3]) - inter
    return np.where(union > 0, inter / np.where(union > 0, union, 1), 0.0)


def union_box(boxes: Iterable[Box]) -> Box | None:
    boxes = list(boxes)
    if not boxes:
        return None
    x0 = min(b[0] for b in boxes)
    y0 = min(b[1] for b in boxes)
    x1 = max(b[0] + b[2] for b in boxes)
    y1 = max(b[1] + b[3] for b in boxes)
    return (x0, y0, x1 - x0, y1 - y0)


def box_center_inside(box: Box, container: Box, tolerance: float = 0.0) -> bool:
    cx, cy = box[0] + box[2] / 2, box[1] + box[3] / 2
    return (container[0] - tolerance <= cx <= container[0] + container[2] + tolerance
            and container[1] - tolerance <= cy <= container[1] + container[3] + tolerance)


def drop_boxes_inside(boxes: Iterable[Box], containers: Sequence[Box], share: float = 0.8) -> list[Box]:
    """Drops boxes with at least `share` of their area inside one container, such as edge blobs of
    glyphs that an OCR line box already covers."""
    out = []
    for box in boxes:
        a = box_area(box)
        if a <= 0 or not any((o := intersect_box(box, c)) is not None and box_area(o) >= share * a for c in containers):
            out.append(box)
    return out


def filter_detected_boxes(boxes: Iterable[Box], viewport: tuple[float, float], min_side_pt: float = 4.0,
                          max_area_share: float = 0.9) -> list[Box]:
    """Drops boxes narrower or shorter than min_side_pt and boxes covering most of the screen."""
    screen_area = viewport[0] * viewport[1]
    return [b for b in boxes if b[2] >= min_side_pt and b[3] >= min_side_pt and box_area(b) < max_area_share * screen_area]


def dedupe_boxes(boxes: Sequence[Box], iou_threshold: float = 0.7) -> list[Box]:
    """Greedy suppression, larger boxes first: keeps one box per cluster of near-identical boxes."""
    ordered = sorted(boxes, key=box_area, reverse=True)
    kept: list[Box] = []
    for box in ordered:
        if not kept or iou_matrix([box], kept).max() < iou_threshold:
            kept.append(box)
    return kept


def group_words_into_lines(words: Sequence[Box], gap_factor: float = 2.0) -> list[Box]:
    """Merges word boxes that share a text line: vertical overlap of at least half the shorter
    height and a horizontal gap below gap_factor times the line height."""
    lines: list[list[float]] = []
    for x, y, w, h in sorted(words, key=lambda b: (b[1], b[0])):
        for line in lines:
            lx, ly, lw, lh = line
            overlap = min(y + h, ly + lh) - max(y, ly)
            gap = max(x - (lx + lw), lx - (x + w))
            if overlap >= 0.5 * min(h, lh) and gap <= gap_factor * max(h, lh):
                x0, y0 = min(lx, x), min(ly, y)
                line[:] = [x0, y0, max(lx + lw, x + w) - x0, max(ly + lh, y + h) - y0]
                break
        else:
            lines.append([x, y, w, h])
    return [tuple(line) for line in lines]  # type: ignore[misc]


@dataclass(frozen=True)
class ReplayBox:
    """One scored replay wireframe: its visible rect, and for text the glyph box replay draws."""

    kind: str
    visible: Box
    text_box: Box | None = None
    line_boxes: tuple[Box, ...] = ()

    @property
    def scored_box(self) -> Box:
        return self.text_box if self.kind == "t" and self.text_box else self.visible


def _has_paint(wf: dict[str, Any]) -> bool:
    if wf.get("op", 1) <= 0:
        return False
    kind = wf["k"]
    if kind == "s":
        bg = wf.get("bg")
        visible_bg = bool(bg) and (len(bg) == 6 or int(bg[6:8], 16) > 2)
        return visible_bg or bool(wf.get("bw") and wf.get("bc"))
    if kind == "t":
        if wf.get("lb") == "drawn":
            return True
        return bool(wf.get("tb")) or (wf.get("t", {}).get("v") is None and bool(wf.get("t", {}).get("m")))
    return kind in ("i", "p", "k")


def replay_boxes(wireframes: Sequence[dict[str, Any]], viewport: tuple[float, float], ignore_top_pt: float = 0.0,
                 min_side_pt: float = 4.0, background_area_share: float = 0.85) -> list[ReplayBox]:
    """Scored wireframes: painted, visible, at least min_side_pt on both sides, not a full-screen
    background, and centred below the ignored top band (the status bar)."""
    screen_area = viewport[0] * viewport[1]
    out: list[ReplayBox] = []
    for wf in wireframes:
        vis = wf.get("vis")
        if not vis or not _has_paint(wf):
            continue
        visible: Box = tuple(vis)  # type: ignore[assignment]
        if visible[2] < min_side_pt or visible[3] < min_side_pt or box_area(visible) >= background_area_share * screen_area:
            continue
        if visible[1] + visible[3] / 2 < ignore_top_pt:
            continue
        text_box = tuple(wf["tb"]) if wf["k"] == "t" and wf.get("tb") else None
        lines = tuple(clipped for line in wf.get("lines", []) if line["vf"] >= 0.5
                      and (clipped := intersect_box(tuple(line["b"]), visible)) is not None)  # type: ignore[arg-type]
        out.append(ReplayBox(wf["k"], visible, text_box, lines))  # type: ignore[arg-type]
    return out


@dataclass(frozen=True)
class LayoutScore:
    mean_best_iou: float | None
    recall_at_50: float | None
    precision_at_50: float | None
    text_label_frame_iou: float | None
    best_ious: list[float]


def layout_score(boxes: Sequence[ReplayBox], detected: Sequence[Box], ocr_words: Sequence[Box]) -> LayoutScore:
    """Best IoU per replay box against the detected boxes. A text wireframe is scored by the glyph
    box replay draws, against the union of the OCR words centred inside its visible rect, or any
    detected box if that is better, because OCR boxes are tight on glyphs and label frames are not.
    A detected box counts toward precision when it matches any scored box or any single drawn text
    line, since OCR reports a two-line label as two lines.
    text_label_frame_iou is the same union scored against the label's whole visible rect."""
    scored = [b.scored_box for b in boxes]
    matrix = iou_matrix(scored, detected)
    best: list[float] = []
    label_frame: list[float] = []
    for i, b in enumerate(boxes):
        value = float(matrix[i].max()) if len(detected) else 0.0
        if b.kind == "t":
            words = union_box(w for w in ocr_words if box_center_inside(w, b.visible, tolerance=2.0))
            if words is not None:
                value = max(value, iou(b.scored_box, words))
                label_frame.append(iou(b.visible, words))
            else:
                label_frame.append(0.0)
        best.append(value)
    precision = None
    if len(detected):
        candidates = scored + [line for b in boxes for line in b.line_boxes]
        precision = float((iou_matrix(candidates, detected).max(axis=0) >= IOU_MATCH).mean()) if candidates else 0.0
    return LayoutScore(
        mean_best_iou=float(np.mean(best)) if best else None,
        recall_at_50=float(np.mean([v >= IOU_MATCH for v in best])) if best else None,
        precision_at_50=precision,
        text_label_frame_iou=float(np.mean(label_frame)) if label_frame else None,
        best_ious=best,
    )


def covered_area(box: Box, covers: Iterable[Box]) -> float:
    """Area of `box` under the union of `covers`."""
    parts = [p for p in (intersect_box(box, c) for c in covers) if p]
    if not parts:
        return 0.0
    xs = sorted({v for x, _, w, _ in parts for v in (x, x + w)})
    total = 0.0
    for left, right in zip(xs, xs[1:]):
        spans = sorted((y, y + h) for x, y, w, h in parts if x <= left and x + w >= right)
        height, bottom = 0.0, -math.inf
        for top, end in spans:
            top = max(top, bottom)
            if end > top:
                height += end - top
                bottom = end
        total += (right - left) * height
    return total


WEB_LABEL: str = "web"


def web_view_words(words: Sequence[Sequence[Any]], wireframes: Sequence[dict[str, Any]]) -> list[dict[str, Any]]:
    """Web view words as replay text lines: each word's visible fraction `vf` excludes the parts native wireframes
    painted after its web view cover, as wireframes.js does for native text. A word outside every web view
    placeholder of the frame is not on screen in the viewer and is dropped."""
    webs = [i for i, wf in enumerate(wireframes) if wf["k"] == "p" and wf.get("lb") == WEB_LABEL and wf.get("vis")]
    out: list[dict[str, Any]] = []
    for text, x, y, w, h, sx, sy, sw, sh in words:
        box, shown = (x, y, w, h), (sx, sy, sw, sh)
        host = next((i for i in reversed(webs) if box_center_inside(shown, wireframes[i]["vis"])), None)
        if host is None or not box_area(box):
            continue
        covers = [wf["vis"] for wf in wireframes[host + 1:] if wf.get("oq")]
        out.append({"s": text, "b": list(box), "vf": round((box_area(shown) - covered_area(shown, covers)) / box_area(box), 3)})
    return out


def tokens(text: str, min_length: int = MIN_TOKEN_LENGTH) -> list[str]:
    """Lowercase alphanumeric runs of at least min_length characters."""
    return [t for t in re.findall(r"[a-z0-9]+", text.lower()) if len(t) >= min_length]


def fuzzy_equal(a: str, b: str, threshold: float = FUZZY_RATIO) -> bool:
    if a == b:
        return True
    shorter, longer = sorted((len(a), len(b)))
    if 2 * shorter / (shorter + longer) < threshold:
        return False
    matcher = SequenceMatcher(None, a, b)
    return matcher.quick_ratio() >= threshold and matcher.ratio() >= threshold


def matched_share(source: Iterable[str], target: Iterable[str], threshold: float = FUZZY_RATIO) -> float | None:
    """Share of distinct source tokens that fuzzily match some target token; None for no source tokens."""
    source_set, target_set = set(source), set(target)
    if not source_set:
        return None
    hits = sum(1 for s in source_set if s in target_set or any(fuzzy_equal(s, t, threshold) for t in target_set))
    return hits / len(source_set)


def text_recall_precision(ocr_tokens: Iterable[str], replay_tokens: Iterable[str]) -> tuple[float | None, float | None]:
    ocr, replay = list(ocr_tokens), list(replay_tokens)
    return matched_share(ocr, replay), matched_share(replay, ocr)


UNKNOWN: str = "unknown"


def classify_screen(frame_tokens: Iterable[str], screens: dict[str, Any]) -> tuple[str, dict[str, float]]:
    """Scores each screen by the weights of its anchors present in the frame (every anchor token
    must fuzzily match a frame token, or match exactly when the anchor's options list it under
    "literal"), keeps screens reaching min_score, and picks the highest priority, then the highest
    score. Returns unknown when none qualifies or the top two tie."""
    present = set(frame_tokens)
    scores: dict[str, float] = {}
    for label, spec in screens.items():
        total = 0.0
        for phrase, weight, *options in spec["anchors"]:
            words = tokens(phrase)
            literal = set(options[0].get("literal", [])) if options else set()
            if words and all(w in present or (w not in literal and any(fuzzy_equal(w, p) for p in present)) for w in words):
                total += weight
        scores[label] = total
    qualified = [(screens[l].get("priority", 1), s, l) for l, s in scores.items() if s >= screens[l].get("min_score", 1)]
    if not qualified:
        return UNKNOWN, scores
    qualified.sort(reverse=True)
    if len(qualified) > 1 and qualified[0][:2] == qualified[1][:2]:
        return UNKNOWN, scores
    return qualified[0][2], scores


def frame_index_at(frame_times_ms: Sequence[float], time_ms: float) -> int | None:
    """The same binary search as ReplayPlayer.frameAt: the last frame whose time is at most time_ms."""
    lo, hi, found = 0, len(frame_times_ms) - 1, -1
    while lo <= hi:
        mid = (lo + hi) >> 1
        if frame_times_ms[mid] <= time_ms:
            found, lo = mid, mid + 1
        else:
            hi = mid - 1
    return None if found < 0 else found


def normalize_vectors(vectors: np.ndarray) -> np.ndarray:
    """Zero-mean, unit-norm rows, so a dot product is the normalized cross-correlation."""
    centered = vectors - vectors.mean(axis=1, keepdims=True)
    norms = np.linalg.norm(centered, axis=1, keepdims=True)
    return centered / np.where(norms > 0, norms, 1)


def similarity_curve(video_vectors: np.ndarray, sample_times_ms: Sequence[float], base_epoch_ms: float,
                     replay_times_ms: Sequence[float], replay_vectors: np.ndarray,
                     offsets_ms: Sequence[int]) -> np.ndarray:
    """Mean NCC between each video sample and the replay frame shown at base + pts + offset, per
    offset. Every sample with any structure counts at every offset, scoring 0 where no replay frame
    exists yet, so an offset cannot gain by pushing mismatched samples out of the replay's span."""
    v = normalize_vectors(np.asarray(video_vectors, float))
    r = normalize_vectors(np.asarray(replay_vectors, float))
    informative = np.linalg.norm(v, axis=1) > 0
    count = int(informative.sum())
    curve = np.full(len(offsets_ms), np.nan)
    if not count:
        return curve
    for i, offset in enumerate(offsets_ms):
        total, any_pair = 0.0, False
        for k, t in enumerate(sample_times_ms):
            j = frame_index_at(replay_times_ms, base_epoch_ms + t + offset)
            if j is not None and informative[k]:
                total += float(v[k] @ r[j])
                any_pair = True
        if any_pair:
            curve[i] = total / count
    return curve


@dataclass(frozen=True)
class TouchAlignment:
    video_start_epoch_ms: float
    matched: int
    actions: int
    touch_downs: int
    residual_ms_p50: float
    residual_ms_max: float
    pairs: list[tuple[float, float]]


def match_touch_offset(touch_downs_ms: Sequence[float], action_starts_ms: Sequence[float],
                       tolerance_ms: float = 30.0) -> TouchAlignment | None:
    """Video start on the device clock from touch-down records and the recording's action times
    (ms into the video). Tries every touch-action pairing as the offset, keeps the one matching the
    most actions to a touch within tolerance_ms (ties: smaller total residual), then returns the
    median of touch - action over the matched pairs. None when fewer than two actions match."""
    downs = sorted(touch_downs_ms)
    if not downs or not action_starts_ms:
        return None

    def pairs_for(offset: float) -> list[tuple[float, float]]:
        out = []
        for a in action_starts_ms:
            i = bisect.bisect_left(downs, a + offset - tolerance_ms)
            if i < len(downs) and downs[i] <= a + offset + tolerance_ms:
                best = min((d for d in downs[i:] if d <= a + offset + tolerance_ms), key=lambda d: abs(d - a - offset))
                out.append((best, a))
        return out

    best_key, best_pairs = None, []
    for d in downs:
        for a in action_starts_ms:
            pairs = pairs_for(d - a)
            key = (len(pairs), -sum(abs(t - x - (d - a)) for t, x in pairs))
            if best_key is None or key > best_key:
                best_key, best_pairs = key, pairs
    if len(best_pairs) < 2:
        return None
    start = statistics.median(t - a for t, a in best_pairs)
    residuals = [abs(t - a - start) for t, a in best_pairs]
    return TouchAlignment(video_start_epoch_ms=start, matched=len(best_pairs), actions=len(action_starts_ms),
                          touch_downs=len(downs), residual_ms_p50=statistics.median(residuals),
                          residual_ms_max=max(residuals), pairs=best_pairs)


@dataclass(frozen=True)
class VideoLatency:
    latency_ms: float | None
    lags_ms: list[float]
    used: int
    frame_ms: float
    stray_lags_ms: list[float] = field(default_factory=list)


def estimate_video_latency(touch_video_ms: Sequence[float], changed_frame_ms: Sequence[float], frame_ms: float,
                           quiet_ms: float = 300.0, max_ms: float = 1500.0, q: float = 0.1,
                           stray_ms: float = 250.0) -> VideoLatency:
    """Video pipeline latency D: per touch (its time mapped into the video by the touch anchor),
    the delay to the first changed video frame at or after it; D is the q-quantile of the delays in
    [0, max_ms] minus one frame. A touch is skipped when the video already changed within quiet_ms
    before it, because the first change after it would belong to an earlier animation. A delay more
    than stray_ms below the median is dropped as stray: no response can reach the video before the
    pipeline delay, so such a change was not caused by the touch (a cursor blink, a late load), and
    one of them among a few touches would otherwise set the quantile."""
    changes = sorted(changed_frame_ms)
    lags: list[float] = []
    for t in touch_video_ms:
        i = bisect.bisect_left(changes, t)
        if i > 0 and changes[i - 1] > t - quiet_ms:
            continue
        if i < len(changes):
            lag = changes[i] - t
            if 0 <= lag <= max_ms:
                lags.append(lag)
    if not lags:
        return VideoLatency(None, [], 0, frame_ms)
    floor = statistics.median(lags) - stray_ms
    kept = sorted(v for v in lags if v >= floor)
    strays = sorted(v for v in lags if v < floor)
    return VideoLatency(max(0.0, quantile(kept, q) - frame_ms), kept, len(kept), frame_ms, strays)


@dataclass(frozen=True)
class Alignment:
    offset_ms: int
    peak: float
    median: float
    prominence: float
    plateau_ms: tuple[int, int]
    half_width_ms: int
    runner_up: float | None
    runner_up_offset_ms: int | None


def choose_offset(offsets_ms: Sequence[int], curve: np.ndarray, plateau_tolerance: float = 1e-4,
                  runner_up_exclusion_ms: int = 500) -> Alignment:
    """Picks the centre of the run of offsets within plateau_tolerance of the peak (sampled
    piecewise-constant frames make flat tops), and reports how sharp the peak is: prominence over
    the curve median, the width where the curve stays above half that prominence, and the best
    value farther than runner_up_exclusion_ms from the peak."""
    offsets = np.asarray(offsets_ms)
    valid = ~np.isnan(curve)
    if not valid.any():
        raise ValueError("no offset overlaps the replay")
    peak_i = int(np.nanargmax(curve))
    peak = float(curve[peak_i])
    lo = hi = peak_i
    while lo > 0 and valid[lo - 1] and curve[lo - 1] >= peak - plateau_tolerance:
        lo -= 1
    while hi < len(curve) - 1 and valid[hi + 1] and curve[hi + 1] >= peak - plateau_tolerance:
        hi += 1
    centre = (lo + hi) // 2
    median = float(np.nanmedian(curve))
    half = peak - (peak - median) / 2
    a = b = peak_i
    while a > 0 and valid[a - 1] and curve[a - 1] >= half:
        a -= 1
    while b < len(curve) - 1 and valid[b + 1] and curve[b + 1] >= half:
        b += 1
    far = valid & (np.abs(offsets - offsets[centre]) > runner_up_exclusion_ms)
    runner_i = int(np.nanargmax(np.where(far, curve, np.nan))) if far.any() else None
    return Alignment(
        offset_ms=int(offsets[centre]), peak=peak, median=median, prominence=peak - median,
        plateau_ms=(int(offsets[lo]), int(offsets[hi])), half_width_ms=int(offsets[b] - offsets[a]),
        runner_up=float(curve[runner_i]) if runner_i is not None else None,
        runner_up_offset_ms=int(offsets[runner_i]) if runner_i is not None else None,
    )


def change_bursts(times_ms: Sequence[float], changed: Sequence[bool], merge_gap_ms: float = 300) -> list[tuple[float, float]]:
    """Merges changed frames closer than merge_gap_ms into (start, end) bursts."""
    bursts: list[list[float]] = []
    for t, c in zip(times_ms, changed):
        if not c:
            continue
        if bursts and t - bursts[-1][1] <= merge_gap_ms:
            bursts[-1][1] = t
        else:
            bursts.append([t, t])
    return [(a, b) for a, b in bursts]


def missing_events(bursts: Sequence[tuple[float, float]], replay_changes_ms: Sequence[float],
                   window_ms: float = 500) -> tuple[list[tuple[float, float]], list[float]]:
    """Video bursts with no replay change within window_ms of the burst, and replay changes with
    no burst within window_ms. All times on the replay clock."""
    changes = sorted(replay_changes_ms)
    missing_in_replay = []
    for start, end in bursts:
        i = bisect.bisect_left(changes, start - window_ms)
        if i >= len(changes) or changes[i] > end + window_ms:
            missing_in_replay.append((start, end))
    missing_in_video = [t for t in changes if not any(s - window_ms <= t <= e + window_ms for s, e in bursts)]
    return missing_in_replay, missing_in_video


def stable_label_changes(times_ms: Sequence[float], labels: Sequence[str], min_samples: int = 2) -> list[tuple[float, str, str]]:
    """(time, previous, new) whenever a known label holding for at least min_samples consecutive
    samples differs from the last such label. The time is its first sample."""
    runs: list[tuple[float, str, int]] = []
    for t, label in zip(times_ms, labels):
        if runs and runs[-1][1] == label:
            runs[-1] = (runs[-1][0], label, runs[-1][2] + 1)
        else:
            runs.append((t, label, 1))
    changes: list[tuple[float, str, str]] = []
    previous: str | None = None
    for t, label, n in runs:
        if label == UNKNOWN or n < min_samples:
            continue
        if previous is not None and label != previous:
            changes.append((t, previous, label))
        previous = label
    return changes


def label_transitions(times_ms: Sequence[float], labels: Sequence[str]) -> list[tuple[float, str]]:
    """(time, label) each time a frame sequence enters a known label."""
    out: list[tuple[float, str]] = []
    previous = None
    for t, label in zip(times_ms, labels):
        if label != previous and label != UNKNOWN:
            out.append((t, label))
        previous = label
    return out


def match_lags(video_changes: Sequence[tuple[float, str, str]], replay_transitions: Sequence[tuple[float, str]],
               before_ms: float = 3000, after_ms: float = 10000) -> list[dict[str, Any]]:
    """For each video label change, the replay transition into the same label nearest in time
    within [-before_ms, +after_ms]; lag = replay time - video time (negative when replay is early)."""
    out = []
    for t, previous, label in video_changes:
        candidates = [r for r, l in replay_transitions if l == label and t - before_ms <= r <= t + after_ms]
        lag = min((r - t for r in candidates), key=abs) if candidates else None
        out.append({"video_ms": t, "from": previous, "to": label, "lag_ms": lag})
    return out


def quantile(values: Sequence[float], q: float) -> float:
    """Hyndman-Fan type 7 (linear interpolation; numpy's default)."""
    v = sorted(values)
    k = (len(v) - 1) * q
    lo = int(k)
    hi = min(lo + 1, len(v) - 1)
    return v[lo] + (v[hi] - v[lo]) * (k - lo)


def median_ci_ranks(n: int, level: float = 0.95) -> tuple[int, int, float] | None:
    """1-based ranks (j, n+1-j) of the distribution-free CI for the median (Le Boudec, Thm 2.1):
    the largest j whose interval reaches level, with its exact confidence. None when n < 6."""
    best = None
    for j in range(1, n // 2 + 1):
        conf = 1 - 2 * sum(math.comb(n, i) for i in range(j)) / 2 ** n
        if conf < level:
            break
        best = (j, n + 1 - j, conf)
    return best


def median_ci(values: Sequence[float], level: float = 0.95) -> tuple[float | None, float | None, float | None]:
    ranks = median_ci_ranks(len(values), level)
    if ranks is None:
        return None, None, None
    v = sorted(values)
    return v[ranks[0] - 1], v[ranks[1] - 1], ranks[2]


def spread(values: Sequence[float]) -> dict[str, float | int | None]:
    """n, p10, p50, p90, min, max and sample SD of values; no mean."""
    v = [x for x in values if x is not None and not (isinstance(x, float) and math.isnan(x))]
    if not v:
        return {"n": 0}
    return {"n": len(v), "p10": quantile(v, 0.1), "p50": quantile(v, 0.5), "p90": quantile(v, 0.9),
            "min": min(v), "max": max(v), "sd": statistics.stdev(v) if len(v) > 1 else None}


def group_by(rows: Iterable[dict[str, Any]], key: Callable[[dict[str, Any]], str]) -> dict[str, list[dict[str, Any]]]:
    out: dict[str, list[dict[str, Any]]] = {}
    for row in rows:
        out.setdefault(key(row), []).append(row)
    return out


SCROLL_MIN_SHARED_WORDS: int = 3
SCROLL_BUCKET_VIEWPORTS: float = 0.5


def scroll_offsets(labels: Sequence[str], words: Sequence[Sequence[tuple[str, float, Sequence[float]]]], viewport_h: float,
                   min_confidence: float = 60.0) -> list[float | None]:
    """Each recording sample's scroll offset in points within its screen, from OCR words alone: the median vertical
    shift of words found once in both this sample and the last sample of the same screen label, accumulated over a
    visit. A visit starts at 0 unless it shares words with the label's last sample. With fewer than
    SCROLL_MIN_SHARED_WORDS shared words the offset carries over, or jumps one viewport if both samples have enough
    words of their own (a scroll too fast to match). Unknown labels get None."""
    last: dict[str, tuple[dict[str, float], float]] = {}
    previous_label: str | None = None
    out: list[float | None] = []
    for label, sample_words in zip(labels, words):
        if label == UNKNOWN:
            out.append(None)
            continue
        counts: dict[str, int] = {}
        for text, conf, _ in sample_words:
            if conf >= min_confidence and len(text) >= MIN_TOKEN_LENGTH:
                counts[text] = counts.get(text, 0) + 1
        here = {text: box[1] + box[3] / 2 for text, conf, box in sample_words if counts.get(text) == 1}
        offset = 0.0
        if label in last:
            ref_words, ref_offset = last[label]
            shared = [ref_words[t] - y for t, y in here.items() if t in ref_words]
            if len(shared) >= SCROLL_MIN_SHARED_WORDS:
                offset = ref_offset + float(np.median(shared))
            elif label == previous_label:
                big_enough = len(here) >= SCROLL_MIN_SHARED_WORDS and len(ref_words) >= SCROLL_MIN_SHARED_WORDS
                offset = ref_offset + (viewport_h if big_enough else 0.0)
        if here:
            last[label] = (here, offset)
        elif label in last:
            last[label] = (last[label][0], offset)
        out.append(offset)
        previous_label = label
    return out


def scroll_state(label: str, offset: float | None, viewport_h: float) -> str | None:
    if offset is None:
        return None
    return f"{label}@{int(round(offset / (viewport_h * SCROLL_BUCKET_VIEWPORTS)))}"


def matched_recall(states: Sequence[str | None], recalls: Sequence[float | None]) -> dict[str, Any]:
    """Text recall that ignores dwell: the mean over (screen, scroll bucket) states of each state's mean frame recall."""
    by_state: dict[str, list[float]] = {}
    for state, recall in zip(states, recalls):
        if state is not None and recall is not None:
            by_state.setdefault(state, []).append(recall)
    per_state = {s: {"recall": round(float(np.mean(v)), 4), "frames": len(v)} for s, v in sorted(by_state.items())}
    mean = float(np.mean([s["recall"] for s in per_state.values()])) if per_state else None
    return {"mean": None if mean is None else round(mean, 4), "states": per_state}
