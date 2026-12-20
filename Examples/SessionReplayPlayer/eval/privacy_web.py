"""Prove structural spans in rrweb events, scoped to one web view and navigation."""

from __future__ import annotations

import json
import math
import re
import subprocess
from collections import defaultdict
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

Span = tuple[int, int, str]
Origin = tuple[str, str, int | None]
ASSET = "otel-asset://replay/"
MIMES = set("""image/png image/apng image/jpeg image/gif image/webp image/svg+xml image/avif image/x-icon
               image/vnd.microsoft.icon image/bmp font/woff font/woff2 font/ttf font/otf""".split())
URL_TAGS = {"href": {"a", "area", "base", "link"}, "src": {"img", "audio", "video", "source", "iframe", "input", "track", "embed"},
            "action": {"form"}, "formaction": {"button", "input"}, "poster": {"video"}, "cite": {"blockquote", "q", "del", "ins"}}
INPUT_TYPES = set("""button checkbox color date datetime-local email file hidden image month number password
                     radio range reset search submit tel text time url week""".split())
SVG_PAINT = {"none", "currentcolor", "context-fill", "context-stroke"}
SVG_VALUES = {"fill": SVG_PAINT, "stroke": SVG_PAINT, "stroke-linecap": {"butt", "round", "square"},
              "stroke-linejoin": {"miter", "round", "bevel", "miter-clip", "arcs"}}
RDFA = {"property", "typeof", "rel", "rev", "vocab", "prefix"}
DNS = re.compile(r"(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)*[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?")


def address(text: str) -> Origin | None:
    if not re.match(r"[a-z][a-z0-9+.-]*://", text) or re.search(r"[\x00-\x20\\\x7f]", text):
        return None
    try:
        url = urlsplit(text)
        host, port = url.hostname, url.port
    except ValueError:
        return None
    if (not host or not DNS.fullmatch(host) or url.scheme in {"data", "file", "javascript", "about", "blob", "otel-asset"}
            or url.netloc.lower() != (host if port is None else f"{host}:{port}")):
        return None
    return url.scheme, host, port if port is not None else {"http": 80, "https": 443}.get(url.scheme)


def populated(root: dict) -> bool:
    node = root
    if node.get("type") != 0:
        return False
    for tag in ("html", "body"):
        matches = [c for c in node.get("childNodes", []) if c.get("type") == 2 and c.get("tagName") == tag]
        if len(matches) != 1:
            return False
        node = matches[0]
    return any(c.get("type") == 2 and c.get("tagName") and type(c.get("id")) is int
               or c.get("type") == 3 and c.get("textContent", "").strip()
               for c in node.get("childNodes", []))


def asset_rows(event: dict) -> list:
    data = event["data"]
    if event["type"] != 5 or data.get("tag") != "otel.asset" or not isinstance(data.get("payload"), dict):
        return []
    return [row for row in data["payload"].get("a", []) if isinstance(row, list) and len(row) == 3
            and all(isinstance(v, str) for v in row) and re.fullmatch("[a-f0-9]{64}", row[1]) and row[2] in MIMES]


class WebCapture:
    def __init__(self) -> None:
        self.expected = False
        self.documents = 0
        self.invalid = False
        self.events: dict[tuple, list] = defaultdict(list)
        self.fields: dict[tuple[int, str | int], list[Span]] = defaultdict(list)
        self.spans: dict[int, list[Span]] = {}
        self.styles: dict[tuple, list] = defaultdict(list)

    def batch(self, scope: tuple, ts: int, seq: int, events: Any) -> None:
        if not isinstance(events, list):
            self.invalid = True
            return
        for i, ev in enumerate(events):
            if isinstance(ev, dict) and isinstance(ev.get("data"), dict) and type(ev.get("type")) is int:
                self.events[scope].append((ev.get("timestamp", ts), seq, i, ev))

    def failures(self) -> list[str]:
        failures = []
        if self.expected and not self.documents:
            failures.append("unmeasured: no populated web document")
        if self.invalid:
            failures.append("unmeasured: incomplete or invalid web batch")
        return failures

    def inspect(self) -> None:
        for timeline in self.events.values():
            batches: dict[int, set] = defaultdict(set)
            for t, seq, _, ev in timeline:
                batches[t].add(seq)
                if ev["type"] == 2 and populated(ev["data"].get("node", {})):
                    self.documents += 1
            ambiguous = {t for t, _, _, ev in timeline if ev["type"] == 4 and len(batches[t]) > 1}
            events = []
            for t, _, _, ev in sorted(timeline, key=lambda x: x[:3]):
                if events and (ev["type"] == 4 or t in ambiguous):
                    self.document(events)
                    events = []
                if t not in ambiguous:
                    events.append(ev)
            if events:
                self.document(events)
        if self.styles:
            result = subprocess.run(["node", str(Path(__file__).with_name("privacy_css.mjs"))],
                                    input=json.dumps(list(self.styles)), text=True, capture_output=True, timeout=120)
            if result.returncode:
                raise RuntimeError("offline CSS analysis failed")
            for fields, spans in zip(self.styles.values(), json.loads(result.stdout), strict=True):
                for field in fields:
                    self.fields[field] = spans

    def fixed(self, obj, key, kind="web syntax"):
        self.fields[id(obj), key].append((0, len(obj[key]), kind))

    def url(self, obj, key, origin):
        value = obj[key]
        prefix = origin[0] + ":" if origin and value.startswith("//") else ""
        parts = address(prefix + value)
        if parts:
            scheme, host, _ = parts
            if not prefix and scheme in {"https", "http"}:
                self.fields[id(obj), key].append((0, len(scheme), "web syntax"))
            if parts == origin:
                start = len(scheme) + 3 - len(prefix)
                self.fields[id(obj), key].append((start, start + len(host), "web page host"))

    def document(self, events):
        proofs = defaultdict(set)
        for event in events:
            for name, digest, mime in asset_rows(event):
                if (event["data"]["payload"].get("o") == ASSET and re.fullmatch("[a-f0-9]{32}(?:0|[1-9a-z][0-9a-z]?)", name)
                        and int(name[32:], 36) < 300):
                    proofs[ASSET + name].add((digest, mime))
        aliases = {url: next(iter(rows))[1] for url, rows in proofs.items() if len(rows) == 1}
        asset_key = tuple(aliases.items())
        nodes, children = {}, defaultdict(set)
        origin = None

        def css(obj, key, mode="stylesheet", prop=""):
            if isinstance(obj[key], str):
                self.styles[mode, obj[key], prop, asset_key if ASSET in obj[key] else ()].append((id(obj), key))

        def attributes(tag, svg, attrs, page, full):
            for key, value in attrs.items():
                if key == "style" and not full and isinstance(value, dict):
                    for prop, entry in value.items():
                        if isinstance(entry, str):
                            css(value, prop, "value", prop)
                        elif isinstance(entry, list) and len(entry) == 2 and entry[1] == "important":
                            css(entry, 0, "value", prop)
                            css(entry, 1, "priority", prop)
                if not isinstance(value, str):
                    continue
                if key in RDFA or full and tag == "meta" and attrs.get("name") == "viewport" and key == "content":
                    self.fixed(attrs, key, "web vocabulary")
                elif key == "style":
                    css(attrs, key, "declarationList")
                elif key == "_cssText" and tag in {"style", "link"}:
                    css(attrs, key)
                elif tag in URL_TAGS.get(key, ()) or svg and tag == "image" and key in {"href", "xlink:href"}:
                    if (tag == "img" or svg and tag == "image") and aliases.get(value, "").startswith("image/"):
                        self.fixed(attrs, key, "asset metadata")
                    else:
                        self.url(attrs, key, page)
                elif (key == "dir" and value in {"ltr", "rtl", "auto"} or tag == "input" and key == "type" and value in INPUT_TYPES
                      or (svg or tag == "svg") and value.lower() in SVG_VALUES.get(key, ())
                      or full and tag == "meta" and key == "name" and value == "viewport"):
                    self.fixed(attrs, key)

        def visit(node, page, parent=None):
            if type(node.get("id")) is not int:
                return
            kind = node.get("type")
            tag = node.get("tagName") if kind == 2 else None
            svg = node.get("isSVG") is True
            parent_tag = nodes.get(parent, (None,))[0]
            if kind == 0 and parent is not None:
                page = None
            if (kind == 1 and node.get("name") == "html" and not node.get("publicId") and not node.get("systemId")
                    and parent in nodes and nodes[parent][4] == 0):
                self.fixed(node, "name")
            if tag:
                self.fixed(node, "tagName", "web tag name")
                attributes(tag, svg, node.get("attributes", {}), page, True)
            if kind == 3 and parent_tag == "style" and "textContent" in node:
                css(node, "textContent")
            nodes[node["id"]] = (tag, svg, page, parent_tag, kind)
            children[parent].add(node["id"])
            if kind in {0, 2}:
                for child in node.get("childNodes", []):
                    visit(child, page, node["id"])

        for event in events:
            t, data = event["type"], event["data"]
            source = data.get("source") if t == 3 else None
            if t == 4 and isinstance(data.get("href"), str):
                origin = address(data["href"])
                self.url(data, "href", origin)
            elif t == 2:
                nodes.clear()
                children.clear()
                root = data.get("node", {})
                visit(root, origin)
            elif source == 0:
                removed = [row["id"] for row in data.get("removes", [])]
                while removed:
                    ident = removed.pop()
                    nodes.pop(ident, None)
                    removed.extend(children.pop(ident, ()))
                for row in data.get("adds", []):
                    parent = nodes.get(row.get("parentId"))
                    visit(row["node"], parent[2] if parent else None, row.get("parentId"))
                for row in data.get("attributes", []):
                    n = nodes.get(row.get("id"))
                    if n and n[0]:
                        attributes(n[0], n[1], row["attributes"], n[2], False)
                for row in data.get("texts", []):
                    n = nodes.get(row.get("id"))
                    if n and n[3:] == ("style", 3):
                        css(row, "value")
            elif source in (8, 15):
                rows = data.get("adds", []) if source == 8 else [r for s in data.get("styles", []) for r in s.get("rules", [])]
                for row in rows:
                    if "rule" in row:
                        css(row, "rule")
                for key in ("replace", "replaceSync"):
                    if source == 8 and key in data:
                        css(data, key)
            elif source == 13:
                for key in ("set", "remove"):
                    decl = data.get(key)
                    if isinstance(decl, dict) and isinstance(prop := decl.get("property"), str):
                        css(decl, "property", "property", prop)
                        if key == "set" and "value" in decl:
                            css(decl, "value", "value", prop)
                            if decl.get("priority") == "important":
                                css(decl, "priority", "priority", prop)
            elif t == 5 and data.get("tag") == "otel.safe-area":
                insets = data.get("payload")
                if (isinstance(insets, dict) and insets.keys() == {"top", "right", "bottom", "left"}
                        and all(type(v) in (int, float) and 0 <= v < math.inf for v in insets.values())):
                    self.fixed(data, "tag", "SDK label")
            elif rows := asset_rows(event):
                payload = data["payload"]
                self.fixed(data, "tag", "asset metadata")
                if payload.get("o") == ASSET and any(aliases.get(ASSET + n) == m for n, _, m in rows):
                    self.fixed(payload, "o", "asset metadata")
                elif isinstance(payload.get("o"), str):
                    self.url(payload, "o", origin)
                for row in rows:
                    if payload.get("o") == ASSET and aliases.get(ASSET + row[0]) == row[2]:
                        self.fixed(row, 0, "asset metadata")
                    else:
                        self.url(row, 0, origin)
                    for key in (1, 2):
                        self.fixed(row, key, "asset metadata")
