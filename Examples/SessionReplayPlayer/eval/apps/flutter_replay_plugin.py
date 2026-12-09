#!/usr/bin/env python3
"""Adds the fork's Flutter plugin, flutter/opentelemetry_session_replay, to a Flutter app checkout.

    flutter_replay_plugin.py <package-dir> <sdk-revision> <dart-file>...

Vendors the plugin from the fork at <sdk-revision> into <package-dir>/third_party/, pins its
Package.swift's opentelemetry-swift dependency to the same revision (the app's own package reference
must name it too, or SwiftPM resolves two revisions of one package and fails), adds it to
<package-dir>/pubspec.yaml as a path dependency, and starts it right after every runApp(...) call
in each <dart-file>. Run it on a freshly reset checkout; it refuses a pubspec that already has it.
"""
import io
import re
import shutil
import sys
import tarfile
import urllib.request
from pathlib import Path

PLUGIN = "opentelemetry_session_replay"
IMPORT = f"import 'package:{PLUGIN}/{PLUGIN}.dart' as otel_replay;"
START = "otel_replay.SessionReplay.start();"


def vendor(package_dir: Path, revision: str) -> Path:
    dest = package_dir / "third_party" / PLUGIN
    shutil.rmtree(dest, ignore_errors=True)
    url = f"https://codeload.github.com/williazz/opentelemetry-swift/tar.gz/{revision}"
    prefix = f"opentelemetry-swift-{revision}/flutter/{PLUGIN}/"
    with urllib.request.urlopen(url, timeout=300) as response:
        archive = tarfile.open(fileobj=io.BytesIO(response.read()), mode="r:gz")
    members = [m for m in archive.getmembers() if m.name.startswith(prefix) and m.isfile()]
    if not members:
        sys.exit(f"flutter/{PLUGIN} is not in williazz/opentelemetry-swift at {revision}")
    for member in members:
        target = dest / member.name[len(prefix):]
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(archive.extractfile(member).read())
    package_swift = dest / "ios" / PLUGIN / "Package.swift"
    text, count = re.subn(r'(url: "https://github\.com/williazz/opentelemetry-swift\.git", revision: ")[0-9a-f]{40}"',
                          rf'\g<1>{revision}"', package_swift.read_text())
    if count != 1:
        sys.exit(f"expected one opentelemetry-swift revision in {package_swift}, found {count}")
    package_swift.write_text(text)
    return dest


def add_dependency(package_dir: Path) -> None:
    pubspec = package_dir / "pubspec.yaml"
    text = pubspec.read_text()
    if re.search(rf"^  {PLUGIN}:", text, re.M):
        sys.exit(f"{pubspec} already depends on {PLUGIN}")
    text, count = re.subn(r"^dependencies:\n", f"dependencies:\n  {PLUGIN}:\n    path: third_party/{PLUGIN}\n", text,
                          count=1, flags=re.M)
    if count != 1:
        sys.exit(f"no top-level dependencies: in {pubspec}")
    pubspec.write_text(text)


def start_after_run_app(dart_file: Path) -> None:
    text = dart_file.read_text()
    out, i, count = [], 0, 0
    for match in re.finditer(r"\brunApp\(", text):
        depth, j = 1, match.end()
        while depth:
            depth += {"(": 1, ")": -1}.get(text[j], 0)
            j += 1
        line_start = text.rfind("\n", 0, match.start()) + 1
        indent = re.match(r"[ \t]*", text[line_start:]).group(0)
        arrow = re.search(r"=>\s*$", text[line_start:match.start()])
        if arrow:
            inner = indent + "  "
            out += [text[i:line_start + arrow.start()], f"{{\n{inner}{text[match.start():j]};\n{inner}{START}\n{indent}}}"]
        else:
            if text[j] != ";":
                sys.exit(f"runApp(...) at offset {match.start()} of {dart_file} is not a statement")
            j += 1
            out += [text[i:j], f"\n{indent}{START}"]
        i, count = j, count + 1
    if not count:
        sys.exit(f"no runApp( in {dart_file}")
    text = "".join(out) + text[i:]
    imports = list(re.finditer(r"^import [^;]+;\n", text, re.M))
    at = imports[-1].end() if imports else 0
    dart_file.write_text(text[:at] + IMPORT + "\n" + text[at:])


def main() -> None:
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    package_dir, revision, dart_files = Path(sys.argv[1]), sys.argv[2], [Path(p) for p in sys.argv[3:]]
    if not re.fullmatch(r"[0-9a-f]{40}", revision):
        sys.exit(f"sdk-revision must be a 40-hex commit: {revision}")
    vendor(package_dir, revision)
    add_dependency(package_dir)
    for dart_file in dart_files:
        start_after_run_app(dart_file)
    print(f"{PLUGIN} at {revision} in {package_dir}, started in {', '.join(map(str, dart_files))}")


if __name__ == "__main__":
    main()
