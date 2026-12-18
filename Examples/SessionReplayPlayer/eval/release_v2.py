"""Opt-in structural exceptions for the offline release-v2 OCR-word gate."""

from __future__ import annotations

import bisect
import json
import re
from collections import Counter, defaultdict
from functools import lru_cache
from typing import Any
from urllib.parse import urlsplit

import tinycss2
from cssselect2.parser import SelectorError, parse as selectors

Span = tuple[int, int]
Spans = tuple[Span, ...]
HOST = re.compile(r"(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}")
NUMBER = r"(?:0|[1-9][0-9]{0,4})(?:\.[0-9]{1,5})?"
VIEWPORT = re.compile(rf"(?:width=(?:device-width|{NUMBER})|height=(?:device-height|{NUMBER})"
                      rf"|(?:maximum|minimum|initial)-scale={NUMBER}|user-scalable=(?:yes|no|0|1)|viewport-fit=(?:auto|cover|contain))")
PSEUDOS = frozenset("""root scope empty first-child last-child only-child first-of-type last-of-type only-of-type
focus focus-visible focus-within hover active disabled enabled checked indeterminate required optional read-only
read-write placeholder-shown valid invalid link any-link""".split())
ELEMENTS = frozenset("before after first-letter first-line selection marker placeholder".split())
TAGS = frozenset("""a abbr address area article aside audio b base bdi bdo blockquote body br button canvas caption cite
code col colgroup data datalist dd del details dfn dialog div dl dt em embed fieldset figcaption figure footer form
h1 h2 h3 h4 h5 h6 head header hgroup hr html i iframe img input ins kbd label legend li link main map mark menu
meta meter nav noscript object ol optgroup option output p picture pre progress q rp rt ruby s samp section select
slot small source span strong style sub summary sup table tbody td template textarea tfoot th thead time title tr
track u ul var video wbr svg circle clipPath clippath defs desc ellipse g image line linearGradient lineargradient
mask path pattern polygon polyline radialGradient radialgradient rect stop symbol text tspan use""".split())
LABELS = frozenset("keyboard hidden remote web fill fit icon drawn map metal opengl video scene camera reality sprite safari sign-in".split())
URL_TAGS = {"href": {"a", "area", "base", "link"}, "src": {"img", "audio", "video", "source", "iframe", "input", "track", "embed"},
            "action": {"form"}, "formaction": {"button", "input"}, "poster": {"video"}, "cite": {"blockquote", "q", "del", "ins"}}
OPAQUE = re.compile(r"data-p([0-9a-z]{1,7})-([0-9a-z]{1,7})-([0-9a-z]{1,3})")
MEDIA_TERM = re.compile(r"(?:\((?:(?:min-|max-)?(?:width|height):[0-9]{1,5}(?:\.[0-9]{1,4})?(?:px|em|rem)"
                        r"|orientation:(?:landscape|portrait)|prefers-color-scheme:(?:dark|light)"
                        r"|prefers-reduced-motion:(?:reduce|no-preference))\))")


def generated_name(name: str) -> bool:
    match = OPAQUE.fullmatch(name)
    return bool(match and all((part == "0" or not part.startswith("0")) and int(part, 36) < bound
                              for part, bound in zip(match.groups(), (2**32, 2**32, 8192))))


@lru_cache(maxsize=8)
def css_spans(text: str, *, nested_pseudos: bool = False) -> Spans:
    if len(text) > 524288 or any(char in text for char in "\r\f\0"):
        return ()
    tokens = tinycss2.parse_component_value_list(text)
    todo = [(tokens, 0)]
    while todo:
        group, depth = todo.pop()
        if depth > 32:
            return ()
        for token in group:
            if token.type == "error":
                return ()
            children = getattr(token, "content", getattr(token, "arguments", None))
            if children is not None:
                todo.append((children, depth + 1))
    # The tokenizer recovers unclosed strings, comments and blocks at EOF.
    if tinycss2.serialize(tokens) != text:
        return ()
    lines = [0] + [m.end() for m in re.finditer("\n", text)]
    spans: list[Span] = []

    def mark(token: Any, value: str, length: int) -> None:
        offset = lines[token.source_line - 1] + token.source_column - 1
        if text.startswith(value, offset):
            spans.append((offset, offset + length))

    groups = [tokens]
    while groups:
        rules = tinycss2.parse_rule_list(groups.pop(), skip_comments=True, skip_whitespace=True)
        for rule in rules:
            if rule.type == "error":
                return ()
            if rule.type == "at-rule":
                if rule.at_keyword == "media" and rule.content is not None:
                    terms = tinycss2.serialize(rule.prelude).strip().split(" and ")
                    if all((i == 0 and t in {"all", "screen", "print"}) or MEDIA_TERM.fullmatch(t) for i, t in enumerate(terms)):
                        groups.append(rule.content)
                continue
            if rule.type != "qualified-rule":
                continue
            declarations = tinycss2.parse_declaration_list(rule.content, skip_whitespace=True, skip_comments=True)
            if any(d.type != "declaration" for d in declarations):
                continue
            prelude = rule.prelude
            if len(tinycss2.serialize(prelude)) > 4096:
                continue
            try:
                list(selectors(prelude))
            except (SelectorError, RecursionError):
                continue
            if nested_pseudos:
                from release_v3 import nested_pseudo_tokens

                for token in nested_pseudo_tokens(prelude):
                    mark(token, token.value, len(token.value))
            for i, token in enumerate(prelude):
                if i and prelude[i - 1] == ":" and token.type == "ident":
                    double = i >= 2 and prelude[i - 2] == ":"
                    names = ELEMENTS if double else PSEUDOS | {"before", "after", "first-line", "first-letter"}
                    if token.value in names:
                        mark(token, token.value, len(token.value))
                if token.type == "[] block":
                    fields = [t for t in token.content if t.type != "whitespace"]
                    if (len(fields) == 1 or (len(fields) == 3 and fields[1] == "=" and fields[2].type == "string")):
                        if fields[0].type == "ident" and generated_name(fields[0].value):
                            mark(fields[0], fields[0].value, 4)
    return tuple(sorted(spans))


def viewport_spans(text: str) -> Spans:
    if len(text) > 512 or not all(VIEWPORT.fullmatch(d) for d in text.split(",")):
        return ()
    return tuple(m.span() for m in re.finditer(r"[^=,]+", text))


def host_spans(text: str, hosts: frozenset[str]) -> Spans:
    if not text.startswith(("https://", "http://")) or any(ord(c) <= 32 or c in "\\\x7f" for c in text):
        return ()
    try:
        parsed = urlsplit(text)
    except ValueError:
        return ()
    if parsed.netloc not in hosts or parsed.hostname != parsed.netloc:
        return ()
    start = len(parsed.scheme) + 3
    return ((start, start + len(parsed.netloc)),)


def items(value: Any) -> list:
    return value if isinstance(value, list) else []


class ReleaseV2:
    gate_version = "release-v2"
    nested_pseudos = False

    def __init__(self, hosts: frozenset[str]) -> None:
        if not isinstance(hosts, frozenset) or not all(isinstance(h, str) and HOST.fullmatch(h) for h in hosts):
            raise ValueError("expected frozen set of literal lowercase DNS hosts")
        self.hosts = hosts
        self.counts: Counter[tuple[str, str]] = Counter()
        self.spans: dict[tuple[str, str], set[Spans]] = defaultdict(set)

    def mark(self, text: str, path: str, spans: Spans) -> None:
        if spans:
            self.counts[text, path] += 1
            self.spans[text, path].add(spans)

    def resource(self, attrs: list[dict]) -> None:
        for attr in attrs:
            text = attr.get("value", {}).get("stringValue")
            if isinstance(text, str) and text.lstrip()[:1] not in ("{", "["):
                self.mark(text, f"resource.{attr['key']}", ((0, len(text)),))

    def body(self, name: str, raw: str) -> None:
        if name not in {"session.replay.snapshot", "session.replay.mutation", "session.replay.web"}:
            return
        body = json.loads(raw)
        path = f"{name} body"
        if name == "session.replay.web":
            events = body.get("ev")
            if isinstance(events, str):
                events = json.loads(events)
            if "ck" in body or "ep" in body:
                raise ValueError("invalid web chunk")
            self.events(events, path + ".ev")
            return
        rows = ([(n, ".wf[]") for n in items(body.get("wf"))] if name == "session.replay.snapshot" else
                [(n, ".up[]") for n in items(body.get("up"))] +
                [(a[1], ".add[][]") for a in items(body.get("add")) if isinstance(a, list) and len(a) == 2])
        for node, suffix in rows:
            if isinstance(node, dict) and type(node.get("id")) is int:
                label = node.get("lb")
                if isinstance(label, str) and label in LABELS:
                    self.mark(label, path + suffix + ".lb", ((0, len(label)),))

    def events(self, events: Any, path: str) -> None:
        if not isinstance(events, list):
            return
        for event in events:
            if not isinstance(event, dict) or type(event.get("type")) is not int or not isinstance(event.get("data"), dict):
                continue
            data = event["data"]
            prefix = path + "[].data"
            if event["type"] == 4 and isinstance(data.get("href"), str):
                self.mark(data["href"], prefix + ".href", host_spans(data["href"], self.hosts))
            elif event["type"] == 2:
                self.node(data.get("node"), prefix + ".node")
            elif event["type"] == 3 and type(data.get("source")) is int and data["source"] == 0:
                for add in items(data.get("adds")):
                    if isinstance(add, dict) and type(add.get("parentId")) is int:
                        self.node(add.get("node"), prefix + ".adds[].node")

    def node(self, node: Any, path: str, parent: str | None = None) -> None:
        if not isinstance(node, dict) or type(node.get("id")) is not int or type(node.get("type")) is not int:
            return
        kind = node["type"]
        tag = node.get("tagName")
        if kind == 3 and parent == "style" and isinstance(text := node.get("textContent"), str):
            self.mark(text, path + ".textContent", css_spans(text, nested_pseudos=self.nested_pseudos))
        if kind not in (0, 2) or not isinstance(node.get("childNodes"), list):
            return
        if kind == 2:
            attrs = node.get("attributes")
            if not isinstance(tag, str) or tag not in TAGS or not isinstance(attrs, dict):
                return
            self.mark(tag, path + ".tagName", ((0, len(tag)),))
            for key, text in attrs.items():
                if not isinstance(text, str):
                    continue
                field = f"{path}.attributes.{key}"
                if tag in URL_TAGS.get(key, ()):
                    self.mark(text, field, host_spans(text, self.hosts))
                elif tag == "meta" and attrs.get("name") == "viewport" and key == "content":
                    self.mark(text, field + "[viewport]", viewport_spans(text))
                elif tag in ("style", "link") and key == "_cssText":
                    self.mark(text, field, css_spans(text, nested_pseudos=self.nested_pseudos))
        for child in node["childNodes"]:
            self.node(child, path + ".childNodes[]", tag if kind == 2 else None)

    def finish(self, leaves: list[tuple[str, str]]) -> None:
        # Nightly paths erase array indices, escape no keys, and unpack nested JSON.
        # If even one occurrence lacks structural proof, it must still gate.
        for key, count in Counter(leaves).items():
            if count != self.counts[key]:
                self.spans.pop(key, None)

    def report_only(self, text: str, path: str, start: int, end: int) -> bool:
        groups = self.spans.get((text, path))
        if not groups:
            return False
        for spans in groups:
            i = bisect.bisect_right(spans, (start, len(text) + 1)) - 1
            if i < 0 or spans[i][1] < end:
                return False
        return True
