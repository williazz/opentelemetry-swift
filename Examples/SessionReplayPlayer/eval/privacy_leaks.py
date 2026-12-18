#!/usr/bin/env python3
"""Find on-screen text that one run's exported records carry verbatim.

    python eval/privacy_leaks.py <run_dir> [--screens eval/apps/<app>/screens-<app>.json]
                                 [--fps 2] [--ground-truth <run_dir> ...]

Reads <run_dir>/{logs.jsonl,recording.mp4,run.json}; writes <run_dir>/eval/privacy-leaks.json and
exits 1 when the run leaked, sent image bytes or recorded touch samples, or could not be measured.
Leaks found only in fields the screen doesn't fill (REPORTED_ONLY_KINDS) are reported, not failed, as
are leaks found only in those and the --known-defect-kind kinds.

Ground truth is the text the device showed: Tesseract words at OCR_MIN_CONFIDENCE or above in the
run's own recording, sampled at --fps below the screens file's ignore_top_pt band, plus the words
in the OCR caches score_run.py left in each --ground-truth run (other tours of the same app).
Each word loses surrounding punctuation and counts when 4 or more characters remain.

A leak is a ground-truth word found case-sensitively in any string value a record carries, bounded
on both sides by a non-alphanumeric character or the string's end: resource attributes, record
attributes and the body, with JSON bodies (and JSON strings inside them, such as a web record's
ev, whose chunks are joined first) walked down to their string values. Keys are field names and are
not searched. Each leak names its fields and their kinds: resource attribute (set by the app's
developer), SDK label (a wireframe's lb, from a fixed vocabulary), web tag name, web vocabulary
(RDFa property, typeof, rel, rev, vocab and prefix, and the viewport meta content), web URL (a URL
attribute, or a URL or relative reference in any web value), web style, web id, class or data-* (sent
as they are under masking, as style sheets select on them; attributes that hold id references, such
as aria-labelledby, count as ids), other web attribute, or text.

Also counted: image bytes (decoded d of session.replay.resource records), touch samples (tch in
replay bodies) and clicks (app.screen.click and app.widget.click events, reported only).
"""

from __future__ import annotations

import argparse
import base64
import bisect
import json
import os
import re
import sys
from pathlib import Path
from typing import TYPE_CHECKING, Any, Iterator

if TYPE_CHECKING:
    from release_v2 import ReleaseV2

import score_run as sr

MIN_WORD_LENGTH: int = 4
DEFAULT_IGNORE_TOP_PT: float = 54.0
PATHS_PER_LEAK: int = 5
CLICK_EVENTS: frozenset[str] = frozenset({"app.screen.click", "app.widget.click"})
WEB_EVENT: str = "session.replay.web"
REPORTED_ONLY_KINDS: frozenset[str] = frozenset({"resource attribute", "SDK label", "web tag name", "web vocabulary"})
VOCABULARY_ATTRIBUTES: tuple[str, ...] = ("property", "typeof", "rel", "rev", "vocab", "prefix", "content[viewport]")
ID_REFERENCE_ATTRIBUTES: tuple[str, ...] = ("aria-labelledby", "aria-describedby", "aria-controls", "aria-owns", "aria-activedescendant",
                                            "aria-details", "aria-errormessage", "aria-flowto", "for", "headers", "list", "form", "itemref")
EDGE_PUNCTUATION: re.Pattern[str] = re.compile(r"^[^0-9A-Za-z]+|[^0-9A-Za-z]+$")


def ground_truth_word(text: str) -> str | None:
    word = EDGE_PUNCTUATION.sub("", text)
    return word if len(word) >= MIN_WORD_LENGTH else None


def words_from_ocr(samples: list[list[list[Any]]]) -> set[str]:
    words: set[str] = set()
    for sample in samples:
        for text, conf, _ in sample:
            word = ground_truth_word(text) if float(conf) >= sr.OCR_MIN_CONFIDENCE else None
            if word:
                words.add(word)
    return words


def any_value_strings(value: dict[str, Any], path: str) -> Iterator[tuple[str, str]]:
    """String leaves of an OTLP AnyValue."""
    if "stringValue" in value:
        yield from json_strings(value["stringValue"], path)
    elif "arrayValue" in value:
        for index, item in enumerate(value["arrayValue"].get("values", [])):
            yield from any_value_strings(item, f"{path}[{index}]")
    elif "kvlistValue" in value:
        yield from attribute_strings(value["kvlistValue"].get("values", []), path)


def attribute_strings(attributes: list[dict[str, Any]], path: str) -> Iterator[tuple[str, str]]:
    for attribute in attributes:
        yield from any_value_strings(attribute.get("value", {}), f"{path}.{attribute['key']}")


def json_strings(text: str, path: str) -> Iterator[tuple[str, str]]:
    """The string itself, or its string leaves when it holds a JSON object or array."""
    if text.lstrip()[:1] in ("{", "["):
        try:
            parsed = json.loads(text)
        except json.JSONDecodeError:
            parsed = None
        if isinstance(parsed, (dict, list)):
            yield from parsed_strings(parsed, path)
            return
    yield text, path


def parsed_strings(value: Any, path: str) -> Iterator[tuple[str, str]]:
    if isinstance(value, str):
        yield from json_strings(value, path)
    elif isinstance(value, dict):
        viewport = value.get("name") == "viewport"
        for key, item in value.items():
            yield from parsed_strings(item, f"{path}.{key}{'[viewport]' if viewport and key == 'content' else ''}")
    elif isinstance(value, list):
        for item in value:
            yield from parsed_strings(item, f"{path}[]")


def read_records(logs_path: Path, *, policy: ReleaseV2 | None = None) -> tuple[list[tuple[str, dict[str, Any]]], list[tuple[str, str]]]:
    """Log records with their event names, and every string the export carries with its path. A web record's
    chunks (ck, ep) are joined into its ev; a batch missing a chunk is searched piece by piece."""
    records: list[tuple[str, dict[str, Any]]] = []
    strings: list[tuple[str, str]] = []
    chunks: dict[tuple[Any, ...], dict[int, str]] = {}
    for line in logs_path.read_text().splitlines():
        for resource_logs in json.loads(line).get("resourceLogs", []):
            attrs = resource_logs.get("resource", {}).get("attributes", [])
            strings += attribute_strings(attrs, "resource")
            if policy is not None:
                policy.resource(attrs)
            for scope_logs in resource_logs.get("scopeLogs", []):
                for record in scope_logs.get("logRecords", []):
                    name = record.get("eventName") or "(no event name)"
                    records.append((name, record))
                    strings += attribute_strings(record.get("attributes", []), f"{name} attributes")
                    body = record.get("body", {})
                    chunk = json.loads(body["stringValue"]) if name == WEB_EVENT and "stringValue" in body else {}
                    if "ck" in chunk and "ep" in chunk:
                        session = next((a["value"].get("stringValue") for a in record.get("attributes", []) if a["key"] == "session.id"), None)
                        index, count = chunk["ck"][0], chunk["ck"][1]
                        pieces = chunks.setdefault((session, chunk.get("wv"), chunk.get("ts"), count), {})
                        if policy is not None:
                            if (not isinstance(chunk["ck"], list) or len(chunk["ck"]) != 2 or type(index) is not int
                                    or type(count) is not int or not 0 <= index < count or index in pieces or "ev" in chunk):
                                raise ValueError("ambiguous web chunk")
                            strings += parsed_strings({k: v for k, v in chunk.items() if k != "ep"}, f"{WEB_EVENT} body")
                        pieces[index] = chunk["ep"]
                    else:
                        strings += any_value_strings(body, f"{name} body")
                        if policy is not None and "stringValue" in body:
                            policy.body(name, body["stringValue"])
    for (_, _, _, count), pieces in chunks.items():
        if len(pieces) == count:
            joined = "".join(pieces[index] for index in range(count))
            strings += json_strings(joined, f"{WEB_EVENT} body.ev")
            if policy is not None:
                policy.events(json.loads(joined), f"{WEB_EVENT} body.ev")
        else:
            if policy is not None:
                raise ValueError("incomplete web chunk set")
            strings += [(piece, f"{WEB_EVENT} body.ep") for piece in pieces.values()]
    if policy is not None:
        policy.finish(strings)
    return records, strings


def in_url(text: str, start: int, end: int) -> bool:
    """Whether text[start:end] lies in a whitespace-delimited token that is a URL or a relative reference."""
    left = max(text.rfind(" ", 0, start), text.rfind("\n", 0, start)) + 1
    right = min((i for i in (text.find(" ", end), text.find("\n", end)) if i >= 0), default=len(text))
    token = text[left:right]
    return "://" in token or token.startswith(("./", "../", "/", "#"))


def field_kind(path: str) -> str:
    if path.startswith("resource."):
        return "resource attribute"
    if path.endswith(".lb"):
        return "SDK label"
    if path.startswith(WEB_EVENT):
        if path.endswith(".tagName"):
            return "web tag name"
        if path.endswith(tuple(f"attributes.{name}" for name in VOCABULARY_ATTRIBUTES)):
            return "web vocabulary"
        if re.search(r"(attributes\.(href|src|srcset|action|poster)|data\.href)$", path):
            return "web URL"
        if path.endswith("attributes._cssText"):
            return "web style"
        if re.search(r"attributes\.(id|class|data-[^.]*)(\.|\[|$)", path) or path.endswith(tuple(f"attributes.{name}" for name in ID_REFERENCE_ATTRIBUTES)):
            return "web id, class or data-*"
        if ".attributes." in path:
            return "web attribute"
    return "text"


def find_leaks(words: set[str], strings: list[tuple[str, str]], *, policy: ReleaseV2 | None = None) -> list[dict[str, Any]]:
    paths_by_text: dict[str, set[str]] = {}
    for text, path in strings:
        paths_by_text.setdefault(text, set()).add(path)
    texts = list(paths_by_text)
    starts: list[int] = []
    offset = 0
    for text in texts:
        starts.append(offset)
        offset += len(text) + 1
    corpus = "\x00".join(texts)
    leaks: list[dict[str, Any]] = []
    for word in sorted(words):
        hits = [m.start() for m in re.finditer(rf"(?<![0-9A-Za-z]){re.escape(word)}(?![0-9A-Za-z])", corpus)]
        if not hits:
            continue
        kinds: set[str] = set()
        gating_kinds: set[str] = set()
        found: set[int] = set()
        for at in hits:
            index = bisect.bisect_right(starts, at) - 1
            found.add(index)
            offset = at - starts[index]
            for path in paths_by_text[texts[index]]:
                kind = field_kind(path)
                url = kind.startswith("web ") and kind not in REPORTED_ONLY_KINDS and in_url(texts[index], offset, offset + len(word))
                hit_kind = "web URL" if url else kind
                kinds.add(hit_kind)
                if policy is not None and not policy.report_only(texts[index], path, offset, offset + len(word)):
                    gating_kinds.add(hit_kind)
        paths = sorted({path for index in found for path in paths_by_text[texts[index]]})
        leaks.append({"word": word, "strings": len(found), "kinds": sorted(kinds),
                      "paths": paths[:PATHS_PER_LEAK], "example": texts[min(found)][:200]})
        if policy is not None:
            leaks[-1]["gating_kinds"] = sorted(gating_kinds)
    return leaks


def first_viewport(records: list[tuple[str, dict[str, Any]]]) -> tuple[float, float] | None:
    for name, record in records:
        if name == "session.replay.snapshot":
            vp = json.loads(record.get("body", {}).get("stringValue") or "{}").get("vp")
            if vp:
                return float(vp[0]), float(vp[1])
    return None


def recording_words(run_dir: Path, viewport: tuple[float, float], ignore_top_pt: float, fps: float,
                    workers: int) -> tuple[set[str], int]:
    cache = run_dir / "eval" / "cache" / "privacy"
    (cache / "video").mkdir(parents=True, exist_ok=True)
    video = run_dir / "recording.mp4"
    samples, _, _, info = sr.read_video_samples(video, cache / "video", fps, ignore_top_pt, viewport)
    geo = sr.Geometry(viewport[0], viewport[1], 0, info["width"], info["height"], ignore_top_pt)
    sr.cached_ocr(samples, geo, cache, workers, video)
    return words_from_ocr([s.words for s in samples]), len(samples)


def check(run_dir: Path, ignore_top_pt: float, fps: float, ground_truth: list[Path], workers: int,
          known_defect_kinds: frozenset[str] = frozenset(), *, release_v2_hosts: frozenset[str] | None = None,
          release_v3_hosts: frozenset[str] | None = None) -> dict[str, Any]:
    run: dict[str, Any] = json.loads((run_dir / "run.json").read_text())
    policy = None
    if release_v3_hosts is not None:
        from release_v3 import ReleaseV3

        if release_v2_hosts is not None or known_defect_kinds:
            raise ValueError("release-v3 cannot combine with v2 or known defect exemptions")
        policy = ReleaseV3(release_v3_hosts)
    if release_v2_hosts is not None:
        from release_v2 import ReleaseV2

        if known_defect_kinds:
            raise ValueError("release-v2 does not accept known defect exemptions")
        policy = ReleaseV2(release_v2_hosts)
    records, strings = read_records(run_dir / "logs.jsonl", policy=policy)
    viewport = first_viewport(records)
    failures: list[str] = []
    words: set[str] = set()
    samples = 0
    if viewport is None or not (run_dir / "recording.mp4").exists():
        failures.append("unmeasured: no replay snapshot or no recording")
    else:
        words, samples = recording_words(run_dir, viewport, ignore_top_pt, fps, workers)
    other_caches = 0
    for other in ground_truth:
        for path in sorted((other / "eval" / "cache").glob("ocr-*.json")):
            words |= words_from_ocr(json.loads(path.read_text()))
            other_caches += 1
    image_bytes = 0
    images = 0
    touch_samples = 0
    clicks = 0
    for name, record in records:
        if name in CLICK_EVENTS:
            clicks += 1
        elif name.startswith("session.replay."):
            body = json.loads(record.get("body", {}).get("stringValue") or "{}")
            touch_samples += len(body.get("tch", []))
            if name == "session.replay.resource" and body.get("d"):
                images += 1
                image_bytes += len(base64.b64decode(body["d"]))
    leaks = find_leaks(words, strings, policy=policy) if words else []
    if policy is not None:
        gating = [leak for leak in leaks if leak["gating_kinds"]]
        if samples == 0 or not words:
            failures.append("unmeasured: no recording samples or OCR words")
    else:
        gating = [leak for leak in leaks if set(leak["kinds"]) - REPORTED_ONLY_KINDS - known_defect_kinds]
    known = [leak for leak in leaks if leak not in gating and set(leak["kinds"]) & known_defect_kinds]
    failures += [f"leaked: {leak['word']} in {leak['paths'][0]}" for leak in gating]
    kinds = {kind: sum(kind in leak["kinds"] for leak in leaks) for kind in sorted({k for leak in leaks for k in leak["kinds"]})}
    if image_bytes:
        failures.append(f"image bytes sent: {image_bytes} in {images} images")
    if touch_samples:
        failures.append(f"touch samples recorded: {touch_samples}")
    return {"run_id": run.get("run_id"), "masking": run.get("masking"), "images_setting": run.get("images"),
            "records": len(records), "strings": len(strings),
            "ground_truth": {"recording_samples": samples, "fps": fps, "ignore_top_pt": ignore_top_pt,
                             "other_ocr_caches": other_caches, "words": len(words)},
            "leak_kinds": kinds, "gating_leaks": len(gating), "known_defect_kinds": sorted(known_defect_kinds),
            "known_defect_leaks": len(known), "leaks": leaks, "image_bytes": image_bytes, "images": images,
            "touch_samples": touch_samples, "clicks": clicks,
            "failures": failures, "passed": not failures,
            **({"report_only_leaks": len(leaks) - len(gating), "gate_version": policy.gate_version} if policy is not None else {})}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("run_dir", type=Path)
    parser.add_argument("--screens", type=Path, help="screens file whose ignore_top_pt drops the status bar band")
    parser.add_argument("--fps", type=float, default=2.0)
    parser.add_argument("--ground-truth", type=Path, nargs="*", default=[],
                        help="scored runs of the same app whose OCR caches add ground-truth words")
    parser.add_argument("--workers", type=int, default=max(1, (os.cpu_count() or 2) - 1))
    parser.add_argument("--known-defect-kind", action="append", default=[], metavar="KIND",
                        help="a field kind whose leaks this app is known to have: reported as a known defect, not failed")
    args = parser.parse_args()
    ignore_top_pt = (float(json.loads(args.screens.read_text()).get("ignore_top_pt", 0)) if args.screens
                     else DEFAULT_IGNORE_TOP_PT)
    result = check(args.run_dir, ignore_top_pt, args.fps, args.ground_truth, args.workers, frozenset(args.known_defect_kind))
    out = args.run_dir / "eval"
    out.mkdir(exist_ok=True)
    (out / "privacy-leaks.json").write_text(json.dumps(result, indent=1) + "\n")
    shown = {k: v for k, v in result.items() if k not in ("leaks", "failures")}
    print(json.dumps(shown | {"leaks": len(result["leaks"]), "failures": result["failures"][:20]}, indent=1))
    sys.exit(0 if result["passed"] else 1)


if __name__ == "__main__":
    main()
