"""Counts what a run's web view events send unmasked under text masking, by kind.

    python eval/web_privacy_check.py <run_dir> [<run_dir> ...]

Reads every rrweb event in logs.jsonl's session.replay.web bodies (their "ev" lists, or their "ep" chunks joined) and
counts:

- text_attributes: alt, title, placeholder, label, value, abbr, summary, download, ARIA text attributes and non-rendering
  <meta> content whose value has a character other than "*" and whitespace;
- url_queries: URLs in URL attributes, srcset, the Meta event's href and otel.asset reports that carry a query or
  fragment (data: and blob: URLs, and same-page references such as "#icon", are skipped);
- css_url_queries: url(...) in attributes, style text, style sheet rules and custom events that carry a query or
  fragment;
- personal_urls: mailto:, tel:, sms: and FaceTime URLs whose address is not masked.

Prints one JSON object per run with the counts and the attribute names behind them. Values are never printed.
"""

import json
import re
import sys
from collections import Counter
from pathlib import Path

TEXT_ATTRIBUTES = re.compile(
    r"^(alt|title|placeholder|label|value|abbr|summary|download|"
    r"aria-(label|description|placeholder|roledescription|valuetext|braillelabel|brailleroledescription))$"
)
URL_ATTRIBUTES = re.compile(r"^(href|src|rr_src|xlink:href|action|formaction|poster|cite|data|background|longdesc|ping|manifest)$")
SRCSET_ATTRIBUTES = re.compile(r"^(srcset|imagesrcset)$")
RENDERING_META = re.compile(r"^(viewport|color-scheme|supported-color-schemes|theme-color)$", re.I)
PERSONAL = re.compile(r"^(mailto|tel|sms|facetime|facetime-audio):", re.I)
CSS_URL = re.compile(r"""url\(\s*(['"]?)([^'")]*)\1\s*\)""")


def masked(value: str) -> bool:
    return re.fullmatch(r"[*\s]*", value) is not None


class Check:
    def __init__(self) -> None:
        self.counts: Counter[str] = Counter()
        self.names: Counter[str] = Counter()

    def url(self, value: str, where: str) -> None:
        url = value.strip()
        if not url or url.startswith("#") or re.match(r"^(data|blob):", url, re.I):
            return
        scheme = PERSONAL.match(url)
        if scheme:
            if not masked(url[len(scheme.group(0)):]):
                self.counts["personal_urls"] += 1
                self.names[where] += 1
        elif "?" in url or "#" in url:
            self.counts["url_queries"] += 1
            self.names[where] += 1

    def css(self, value: object, where: str) -> None:
        if isinstance(value, str):
            for match in CSS_URL.finditer(value):
                url = match.group(2).strip()
                if url and not url.startswith("#") and not re.match(r"^(data|blob):", url, re.I) and ("?" in url or "#" in url):
                    self.counts["css_url_queries"] += 1
                    self.names[where] += 1
        elif isinstance(value, dict):
            for item in value.values():
                self.css(item, where)
        elif isinstance(value, list):
            for item in value:
                self.css(item, where)

    def attributes(self, attributes: dict[str, object], tag: str | None) -> None:
        for name, value in attributes.items():
            if not isinstance(value, str):
                self.css(value, f"{name} (style)")
            elif TEXT_ATTRIBUTES.match(name):
                if not masked(value):
                    self.counts["text_attributes"] += 1
                    self.names[name] += 1
            elif name == "content" and tag == "meta":
                if not RENDERING_META.match(str(attributes.get("name") or "")) and not masked(value):
                    self.counts["text_attributes"] += 1
                    self.names["meta content"] += 1
            elif SRCSET_ATTRIBUTES.match(name):
                for candidate in value.split(","):
                    if candidate.strip():
                        self.url(candidate.strip().split()[0], name)
            elif URL_ATTRIBUTES.match(name):
                self.url(value, name)
            else:
                self.css(value, name)

    def node(self, node: dict[str, object]) -> None:
        if node.get("type") == 2:
            self.attributes(node.get("attributes") or {}, node.get("tagName"))
        elif node.get("type") == 3 and node.get("isStyle"):
            self.css(node.get("textContent"), "style text")
        for child in node.get("childNodes") or []:
            self.node(child)

    def event(self, event: dict[str, object]) -> None:
        data = event.get("data")
        if not isinstance(data, dict):
            return
        kind = event.get("type")
        if kind == 4 and isinstance(data.get("href"), str):
            self.url(data["href"], "page url")
        elif kind == 2:
            self.node(data.get("node") or {})
        elif kind == 3 and data.get("source") == 0:
            for add in data.get("adds") or []:
                self.node(add.get("node") or {})
            for item in data.get("attributes") or []:
                self.attributes(item.get("attributes") or {}, None)
            for text in data.get("texts") or []:
                self.css(text.get("value"), "style text")
        elif kind == 5 and data.get("tag") == "otel.asset":
            payload = data.get("payload") or {}
            for asset in payload.get("a") or []:
                self.url(str(asset[0]), "otel.asset")
            if "u" in payload:
                self.url(str(payload["u"]), "otel.asset")
        elif kind in (3, 5):
            self.css(data, "style rules" if kind == 3 else str(data.get("tag")))


def web_events(run_dir: Path):
    chunks: dict[tuple[int, int], list[str]] = {}
    with open(run_dir / "logs.jsonl", encoding="utf-8") as logs:
        for line in logs:
            for resource in json.loads(line)["resourceLogs"]:
                for scope in resource["scopeLogs"]:
                    for record in scope["logRecords"]:
                        body: str = record.get("body", {}).get("stringValue", "")
                        if not body.startswith("{") or '"wv"' not in body:
                            continue
                        parsed = json.loads(body)
                        if "ck" in parsed:
                            index, count = parsed["ck"]
                            parts = chunks.setdefault((parsed["wv"], parsed["ts"]), [])
                            parts.append(parsed["ep"])
                            if index == count - 1:
                                yield from json.loads("".join(chunks.pop((parsed["wv"], parsed["ts"]))))
                        else:
                            yield from parsed.get("ev", [])


def check(run_dir: Path) -> dict[str, object]:
    found = Check()
    events = 0
    for event in web_events(run_dir):
        events += 1
        found.event(event)
    counts = {key: found.counts[key] for key in ("text_attributes", "url_queries", "css_url_queries", "personal_urls")}
    return {"run": run_dir.name, "web_events": events, **counts, "total": sum(counts.values()), "by_name": dict(found.names.most_common())}


if __name__ == "__main__":
    for argument in sys.argv[1:]:
        print(json.dumps(check(Path(argument))))
