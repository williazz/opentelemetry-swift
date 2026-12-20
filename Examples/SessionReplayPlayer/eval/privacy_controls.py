"""Exercise the privacy scanner on synthetic exports. Run after npm ci and playwright install chromium."""

import json
import tempfile
from pathlib import Path

import privacy_leaks as scanner
from privacy_web import ASSET, WebCapture


def element(i, tag, attrs=None, children=None):
    return {"id": i, "type": 2, "tagName": tag, "attributes": attrs or {}, "childNodes": children or []}


def scan(events, words, *, truncate=False):
    raw = json.dumps(events)
    split = len(raw) // 2
    records = []
    for i, part in enumerate([raw[:split], raw[split:]]):
        body = {"wv": 1, "ts": 100, "ck": [i, 2], "ep": part}
        records.append({"eventName": scanner.WEB_EVENT, "body": {"stringValue": json.dumps(body)}})
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "logs.jsonl"
        path.write_text(json.dumps({"resourceLogs": [{"scopeLogs": [{"logRecords": records[:1] if truncate else records}]}]}))
        web = WebCapture()
        _, strings = scanner.read_records(path, web)
        leaks = scanner.find_leaks(words, strings, web)
        hits = {leak["word"] for leak in leaks}
        gating = {leak["word"] for leak in leaks if set(leak["kinds"]) - scanner.REPORTED_ONLY_KINDS}
        return web, hits, gating


def main():
    body = element(3, "body")
    root = {"type": 0, "id": 1, "childNodes": [{"type": 1, "id": 4, "name": "html", "publicId": "", "systemId": ""},
                                               element(2, "html", children=[body])]}
    events = [{"type": 4, "data": {"href": "https://orchard.example/"}}, {"type": 2, "data": {"node": root}}]
    assert scan(events, set())[0].failures()
    insets = {"top": 0, "right": 0, "bottom": 1.5, "left": 0}
    safe_area = {"tag": "otel.safe-area", "payload": insets}
    assert scan([{"type": 5, "data": safe_area}], {"area"})[1:] == ({"area"}, set())
    for event in [{"type": 4, "data": safe_area},
                  {"type": 5, "data": {**safe_area, "tag": "other.safe-area"}},
                  {"type": 5, "data": {**safe_area, "payload": {**insets, "left": True}}},
                  {"type": 5, "data": {**safe_area, "payload": {"top": 0}}}]:
        assert scan([event], {"area"})[2] == {"area"}
    payload = {**insets, "text": "orchard"}
    assert scan([{"type": 5, "data": {**safe_area, "payload": payload}}], {"area", "orchard"})[2] == {"area", "orchard"}
    alias = "a" * 32 + "0"
    events.append({"type": 5, "data": {"tag": "otel.asset", "payload": {"o": ASSET, "a": [[alias, "0" * 64, "font/woff2"]]}}})
    sheet = ('button:hover{display:inline-flex;grid:"masked" auto / minmax(0,max-content);grid-template:"masked" auto / auto;'
             'grid-template-columns:repeat(2,1fr);'
             'border:1px solid black!important} @font-face{font-family:x;font-display:swap;'
             'src:local("Fixture"),url("' + ASSET + alias + '") format("woff")}'
             '@media (hover: none){a{display:block}}'
             '@supports (display:grid){@media screen{a:not([data-p1-2-3])::before{color:blue}}}'
             '@supports ((-webkit-mask-image:initial) or (mask-image:initial)){a:enabled{list-style-type:disc;'
             'transition:background-color 1s ease;transition-property:width;font-family:Georgia,"Helvetica Neue",serif}}'
             'a{--p1-2-3: color-mix(in srgb, var(--p1-2-4) 40%, transparent)}'
             'a::part(p1-2-3){transition-property:padding-left,padding-right}'
             '@font-feature-values x{@styleset{y:1}}')
    children = [element(5, "a", {"href": "https://orchard.example:443/"}),
                element(6, "svg", {"stroke-linecap": "square", "stroke-linejoin": "round", "fill": "none", "stroke": "currentColor"}),
                element(7, "input", {"type": "search", "style": "list-style:none"}),
                element(8, "style", {"_cssText": sheet}), element(9, "meta", {"name": "viewport"}),
                element(10, "style", children=[{"type": 3, "id": 11, "textContent": "a{position:sticky}"}])]
    body["childNodes"] = children
    events.extend([{"type": 3, "data": {"source": 0, "texts": [{"id": 11, "value": "a{color:blue}"}],
                                       "attributes": [{"id": 6, "attributes": {"fill": "context-fill", "stroke": "context-stroke"}}]}},
                   {"type": 3, "data": {"source": 8, "adds": [{"rule": "a{visibility:hidden}"}]}},
                   {"type": 3, "data": {"source": 13, "set": {"property": "place-content", "value": "center"}}}])
    words = set("""html https orchard square round search list button hover display inline flex grid auto minmax content
                   none currentColor context-fill context-stroke format local
                   template repeat border solid black important font asset replay woff2 viewport sticky blue hidden place center
                   supports media screen data before feature values swap enabled disc color width Georgia Helvetica Neue part left right""".split())
    web, hits, gating = scan(events, words)
    assert web.documents == 1 and not web.failures() and hits == words and not gating, (words - hits, gating)
    assert scan(events, words, truncate=True)[0].invalid
    children.append({"type": 3, "id": 12, "textContent": " ".join(sorted(words))})
    assert scan(events, words)[2] == words
    children.pop()
    children.extend([element(13, "style", {"_cssText": '.hover#button{content:"display";grid:"auto" 1fr / [repeat] 1fr;'
                                                       'animation-name:black;font-family:solid;--list-style:none;'
                                                       'background:url("inline");color:red/* border */}'}),
                     element(14, "a", {"href": "https://orchard.example/orchard?query#fragment", "id": "grid", "class": "flex"}),
                     element(15, "a", {"href": "https://elsewhere.example/", "title": "https://orchard.example/"}),
                     element(16, "input", {"value": "search", "data-note": "font/woff2", "stroke-linejoin": "round"}),
                     element(17, "a", {"href": ASSET + alias}), element(18, "div", {"type": "square", "_cssText": "a{color:blue}"})])
    opposite = set("hover button display auto repeat black solid list inline border orchard query fragment grid flex elsewhere search font woff2 round replay square".split())
    opposite.add("blue")
    assert scan(events, opposite)[2] == opposite
    for css, word in [
        ("[data-secret]{}", "data"), ("[data-p01-2-3]{}", "data"), ("[data-p1-2-zzz]{}", "data"),
        ('[data-p1-2-3="data"]{}', "data"), ("@media orchard{}", "orchard"), ("@font-feature-values feature{}", "feature"),
        ("@supports (font-family:screen){a{color:red}}", "screen"), ("@font-face{font-display:orchard}", "orchard"),
        ("@font-face{font-family:swap}", "swap"), ("@supports (display:grid){.before{color:red}}", "before"),
        ("@supports ((display:grid) or (display:flex)){.enabled{color:red}}", "enabled"),
        ("a:is(:enabled,!!){}", "enabled"), ("a{list-style-type:disc-archive}", "disc"),
        ("a{transition:custom-color 1s}", "color"), ("a{transition-property:--width}", "width"),
        ("a{font-family:Georgia Peach,serif}", "Georgia"), ('a{font-family:"New Georgia"}', "Georgia"),
        ('a{font-family:"Helvetica Neue,serif"}', "Helvetica"), ('a{content:"Georgia"}', "Georgia"),
        ("@font-face{font-family:Georgia}", "Georgia"), ("a{animation-name:width}", "width"),
        ("a{--custom:color-mix(in srgb,red,blue)}", "color"),
        ("a{--p1-2-3:color-mix(in srgb,var(--orchard),blue)}", "color"),
        ("a{--p1-2-3:color-mix(in srgb,orchard,blue)}", "color"),
        ('a{--p1-2-3:"color-mix(in srgb,red,blue)"}', "color"),
        ("a::part(part){}", "part"), ("a::part(p01-2-3){}", "part"), (".part{}", "part"),
        ("a{transition-property:custom-left}", "left"), ("a{transition-property:--right}", "right"),
        ('@font-face{src:url("format.woff") format("woff")}', "format"),
        ('@font-face{src:url("font.woff") format("format")}', "format"),
        ('@font-face{src:local("local")}', "local"), ('@font-face{src:format("woff")}', "format"),
        ('a{src:local("Fixture")}', "local"), ('a{content:"format"}', "format"),
        ('@media (orientation:none){a{color:red}}', "none"),
        ('@supports ((-webkit-mask-image:none) or (mask-image:none)){a{color:red}}', "none"),
    ]:
        body["childNodes"] = [element(19, "style", {"_cssText": css})]
        assert scan(events[:2], {word})[2] == {word}, css
    for tag, key, value, word in [("div", "fill", "none", "none"), ("svg", "title", "none", "none"),
                                  ("svg", "fill", "none orchard", "none"), ("svg", "stroke", "url(#currentColor)", "currentColor"),
                                  ("svg", "fill", "orchard", "orchard")]:
        body["childNodes"] = [element(19, tag, {key: value})]
        assert scan(events[:2], {word})[2] == {word}
    for url in ("https://orchard.example:444/", "http://orchard.example/", "https://orchard.example/orchard"):
        body["childNodes"] = [element(19, "a", {"href": url})]
        assert scan(events[:2], {"orchard"})[2] == {"orchard"}
    body["childNodes"] = [element(20, "a", {"href": "https://orchard.example/"})]
    events.insert(1, {"type": 4, "data": {"href": "https://elsewhere.example/"}})
    assert scan(events[:3], {"orchard"})[2] == {"orchard"}
    print(f"Populated, empty and incomplete captures; {len(words)} syntax/content pairs; {len(opposite)} unsafe contexts passed.")


if __name__ == "__main__":
    main()
