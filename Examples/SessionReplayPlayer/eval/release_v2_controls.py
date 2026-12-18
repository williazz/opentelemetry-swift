"""Local authored controls only; prints labels, verdicts and counts, never export contents."""

import argparse
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

import privacy_leaks as scanner
from release_v2 import ReleaseV2

MARK = "Marigold"
HOSTS = frozenset({"orchard.example"})
URL = "https://orchard.example/"
NAME = "data-p1x0-18z-2"
PASS, GATE, ABSENT = "report", "gate", "absent"


def record(name, body):
    return {"eventName": f"session.replay.{name}", "body": {"stringValue": json.dumps(body)}}


def meta(url):
    return {"type": 4, "data": {"href": url}}


def node(tag="div", attrs=None, children=None):
    return {"id": 2, "type": 2, "tagName": tag, "attributes": attrs or {}, "childNodes": children or []}


def text(value):
    return {"id": 3, "type": 3, "textContent": value}


def snap(element):
    return {"type": 2, "data": {"node": {"id": 1, "type": 0, "childNodes": [element]}}}


def web(*events, chunk_at=None):
    batch = list(events)
    header = {"v": 1, "wv": 1, "ts": 100}
    if chunk_at is None:
        return [record("web", {**header, "ev": batch})]
    raw = json.dumps(batch)
    cut = raw.index(chunk_at) + 3
    return [record("web", {**header, "ck": [index, 2], "ep": part})
            for index, part in enumerate([raw[:cut], raw[cut:]])]


def export(path, records, attrs=()):
    path.write_text(json.dumps({"resourceLogs": [{"resource": {"attributes": list(attrs)},
                                                 "scopeLogs": [{"logRecords": records}]}]}) + "\n")


def controls_15(root):
    film = root / "film.mp4"
    subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "error", "-f", "lavfi", "-i", "color=c=white:s=440x956:r=4:d=3",
                    "-vf", "drawtext=text=Marigold button:fontcolor=black:fontsize=48:x=32:y=320",
                    "-pix_fmt", "yuv420p", str(film)], check=True, timeout=60)
    cases = [
        ("clean", snap(node(children=[text("********")])), None),
        ("fixed_only", snap(node("button")), "web tag name"),
        ("page_url", meta("https://fixture.invalid/" + MARK), "web URL"),
        ("href", snap(node("a", {"href": "/" + MARK})), "web URL"),
        ("id", snap(node(attrs={"id": MARK})), "web id, class or data-*"),
        ("class", snap(node(attrs={"class": MARK})), "web id, class or data-*"),
        ("selected_data", snap(node(attrs={"data-selected": MARK})), "web id, class or data-*"),
        ("structured_data", snap(node(attrs={"data-detail": json.dumps({"heading": MARK})})), "web id, class or data-*"),
        ("style", snap(node("style", {"_cssText": f'.selector::after{{content:"{MARK}"}}'})), "web style"),
        ("attribute", snap(node(attrs={"aria-label": MARK})), "web attribute"),
        ("text", snap(node(children=[text(MARK)])), "text"),
        ("chunked", snap(node(children=[text(MARK)])), "text"),
        ("fixed_and_text", snap(node("button", children=[text("button")])), "text"),
        ("image", snap(node()), None),
        ("touch", snap(node()), None),
    ]
    for label, event, kind in cases:
        dest = root / label
        dest.mkdir()
        shutil.copyfile(film, dest / "recording.mp4")
        (dest / "run.json").write_text(json.dumps({"run_id": label, "masking": "default", "images": "default"}))
        records = [record("snapshot", {"vp": [440, 956]}), *web(event, chunk_at=MARK if label == "chunked" else None)]
        if label == "image":
            records.append(record("resource", {"d": "AQ=="}))
        if label == "touch":
            records.append(record("mutation", {"tch": [[10, 20]]}))
        export(dest / "logs.jsonl", records)
        for mode, args in [("nightly", {}), ("v2", {"release_v2_hosts": HOSTS})]:
            result = scanner.check(dest, 54, 2, [], 1, **args)
            fail = label not in {"clean", "fixed_only"}
            words = result["ground_truth"]
            ok = (words["words"] >= 2 and words["recording_samples"] >= 2 and result["passed"] != fail
                  and (kind is None or result["leak_kinds"].get(kind, 0) > 0)
                  and (result["gating_leaks"] > 0) == (fail and label not in {"image", "touch"})
                  and result["image_bytes"] == int(label == "image") and result["touch_samples"] == int(label == "touch"))
            yield f"{mode}/{label}", ok


def controls_slots():
    def attr(tag, key, value):
        return snap(node(tag, {key: value}))

    def css(source):
        return attr("style", "_cssText", source)

    def sheet(selector, declaration="color:red"):
        return css(selector + "{" + declaration + "}")

    def viewport(value, tag="meta", name="viewport"):
        return snap(node(tag, {"name": name, "content": value}))

    for label, url, expected in [
        ("host", URL, PASS), ("http_host", URL.replace("https:", "http:"), PASS),
        ("host_path", URL + "orchard", GATE), ("host_query", URL + "?key=orchard", GATE),
        ("host_fragment", URL + "#orchard", GATE), ("subdomain", "https://a.orchard.example/", GATE),
        ("suffix", "https://orchard.example.test/", GATE), ("userinfo", "https://name@orchard.example/", GATE),
        ("port", "https://orchard.example:8443/", GATE), ("default_port", "https://orchard.example:443/", GATE),
        ("relative", "//orchard.example/", GATE), ("scheme", "custom://orchard.example/", GATE),
        ("malformed_url", "https://[orchard.example/", GATE),
        ("unknown_host", "https://orchard.invalid/", GATE), ("path_only", "https://unknown.invalid/orchard", GATE),
    ]:
        yield label, "orchard", expected, [meta(url)]
    yield "href_host", "orchard", PASS, [attr("a", "href", URL)]
    yield "href_wrong_tag", "orchard", GATE, [attr("div", "href", URL)]
    yield "href_free_text", "orchard", GATE, [snap(node(children=[text(URL)]))]
    yield "href_unrelated_attr", "orchard", GATE, [attr("a", "title", URL)]
    yield "href_nested_json", "orchard", GATE, [attr("a", "href", json.dumps({"href": URL}))]
    yield "href_wrong_event", "orchard", GATE, [{"type": 5, "data": {"href": URL}}]
    yield "href_mixed_records", "orchard", GATE, [meta(URL), snap(node(children=[text(URL)]))]
    yield "href_identical_flat_paths", "orchard", GATE, [meta(URL), {"type": 5, "data": {"href": URL}}]
    yield "href_embedded_object", "orchard", GATE, [attr("div", "data-extra", json.dumps(meta(URL)))]
    yield "added_element", "orchard", PASS, [{"type": 3, "data": {"source": 0, "adds": [{"parentId": 1, "node": node("a", {"href": URL})}]}}]
    yield "bare_attribute_mutation", "orchard", GATE, [{"type": 3, "data": {"source": 0, "attributes": [{"id": 2, "attributes": {"href": URL}}]}}]
    yield "meta_enum", "cover", PASS, [viewport("width=device-width,viewport-fit=cover")]
    yield "meta_numeric", "initial", PASS, [viewport("initial-scale=1.25")]
    yield "meta_numeric_value", "1234", PASS, [viewport("width=1234")]
    yield "meta_unknown", "cover", GATE, [viewport("width=cover")]
    yield "meta_mixed_invalid", "cover", GATE, [viewport("viewport-fit=cover,poem=cover")]
    yield "meta_invalid_numeric", "initial", GATE, [viewport("initial-scale=1..2")]
    yield "meta_wrong_tag", "cover", GATE, [viewport("viewport-fit=cover", tag="div")]
    yield "meta_wrong_name", "cover", GATE, [viewport("viewport-fit=cover", name="description")]
    yield "meta_fake_element", "cover", GATE, [{"type": 2, "data": {"node": {"attributes": {"name": "viewport", "content": "viewport-fit=cover"}}}}]
    yield "meta_mixed_same_flat_path", "cover", GATE, [viewport("viewport-fit=cover"), viewport("viewport-fit=cover", tag="div")]
    for key in ("property", "typeof", "rel", "rev", "vocab", "prefix", "content[viewport]"):
        yield "rdfa_" + key, "cover", GATE, [attr("meta", key, "cover")]
    yield "pseudo_class", "hover", PASS, [sheet("a:hover")]
    yield "pseudo_element", "before", PASS, [sheet("a::before")]
    yield "media_nested", "hover", PASS, [css("@media screen{a:hover{color:red}}")]
    yield "bad_media", "hover", GATE, [css("@media ##{a:hover{color:red}}")]
    yield "style_text_node", "hover", PASS, [snap(node("style", children=[text("a:hover{color:red}")]))]
    yield "plain_text_node", "hover", GATE, [snap(node(children=[text("a:hover{color:red}")]))]
    yield "nonstyle_attribute", "hover", GATE, [attr("div", "_cssText", "a:hover{color:red}")]
    yield "pseudo_as_class", "hover", GATE, [sheet(".hover")]
    yield "pseudo_as_id", "hover", GATE, [sheet("#hover")]
    yield "pseudo_as_type", "hover", GATE, [sheet("hover")]
    yield "pseudo_as_property", "hover", GATE, [sheet("a:hover", "--hover:red")]
    yield "pseudo_as_value", "hover", GATE, [sheet("a:hover", "font-family:hover")]
    yield "pseudo_string", "hover", GATE, [sheet("a:hover", 'content:"hover"')]
    yield "pseudo_comment", "hover", GATE, [sheet("a:hover", "color:red/* hover */")]
    yield "pseudo_unknown", "orchard", GATE, [sheet("a:orchard")]
    yield "pseudo_mixed_selector", "hover", GATE, [sheet(".hover:hover")]
    yield "css_bad_selector", "hover", GATE, [sheet("a!!:hover")]
    yield "css_unclosed_block", "hover", GATE, [css("a:hover{color:red")]
    yield "css_unclosed_selector", "hover", GATE, [css("a:hover[")]
    yield "css_over_bound", "hover", GATE, [css("a:hover{}" + " " * 524288)]
    yield "data_selector", "data", PASS, [sheet(f"[{NAME}]")]
    yield "data_selector_with_operand", "data", PASS, [sheet(f'[{NAME}="p8-9-a"]')]
    yield "data_original_name", "data", GATE, [sheet("[data-orchard]")]
    yield "data_invalid_nonce", "data", GATE, [sheet("[data-pzzzzzzz-1-0]")]
    yield "data_invalid_index", "data", GATE, [sheet("[data-p1-2-zzz]")]
    yield "data_invalid_leading_zero", "data", GATE, [sheet("[data-p01-2-0]")]
    yield "data_operand", "data", GATE, [sheet(f'[{NAME}="data"]')]
    yield "data_class", "data", GATE, [sheet("." + NAME)]
    yield "data_declaration", "data", GATE, [sheet("a", f'content:"[{NAME}]"')]
    yield "tag_field", "button", PASS, [snap(node("button"))]
    yield "tag_unapproved", "orchard", GATE, [snap(node("orchard"))]
    yield "tag_wrong_context", "button", GATE, [{"type": 2, "data": {"tagName": "button"}}]
    yield "label_in_web", "keyboard", GATE, [{"type": 5, "data": {"lb": "keyboard"}}]
    yield "absent", "orchard", ABSENT, [snap(node())]


def raw_cases():
    def wire(label):
        return [record("snapshot", {"wf": [{"id": 1, "lb": label}]})]

    yield "native_fixed", "keyboard", PASS, wire("keyboard"), []
    yield "native_unknown", "orchard", GATE, wire("orchard"), []
    yield "native_wrong_slot", "keyboard", GATE, [record("snapshot", {"outer": {"lb": "keyboard"}})], []
    yield "native_mixed", "keyboard", GATE, wire("keyboard") + [record("snapshot", {"scr": "keyboard"})], []
    resource = [{"key": "service.name", "value": {"stringValue": "orchard"}}]
    yield "resource_scalar", "orchard", PASS, [], resource
    yield "resource_mixed", "orchard", GATE, web(snap(node(children=[text("orchard")]))), resource
    yield "resource_embedded", "orchard", GATE, [], [{"key": "unexpected", "value": {"stringValue": '{"href":"orchard"}'}}]
    yield "reassembled_host", "orchard", PASS, web(meta(URL), chunk_at="orchard"), []
    yield "reassembled_mixed", "orchard", GATE, web(meta(URL + "orchard"), chunk_at="orchard"), []


def run(root):
    yield from controls_15(root)
    logs = root / "logs.jsonl"
    cases = [(name, word, expected, web(*events), []) for name, word, expected, events in controls_slots()]
    for name, word, expected, records, attrs in [*cases, *raw_cases()]:
        export(logs, records, attrs)
        policy = ReleaseV2(HOSTS)
        _, strings = scanner.read_records(logs, policy=policy)
        leaks = scanner.find_leaks({word}, strings, policy=policy)
        actual = (GATE if leaks[0]["gating_kinds"] else PASS) if leaks else ABSENT
        yield "slot/" + name, actual == expected
    pieces = web(meta(URL), chunk_at="orchard")
    for name, records in [("missing_chunk", pieces[:1]), ("duplicate_chunk", pieces + pieces[:1])]:
        export(logs, records)
        try:
            scanner.read_records(logs, policy=ReleaseV2(HOSTS))
        except ValueError:
            yield "slot/" + name, True
        else:
            yield "slot/" + name, False


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--private-scratch", type=Path, required=True)
    args = parser.parse_args()
    os.umask(0o077)
    passed = True
    with tempfile.TemporaryDirectory(dir=args.private_scratch) as scratch:
        for label, ok in run(Path(scratch)):
            print(json.dumps({"case": label, "controls_pass": ok}), flush=True)
            passed &= ok
    raise SystemExit(0 if passed else 1)
