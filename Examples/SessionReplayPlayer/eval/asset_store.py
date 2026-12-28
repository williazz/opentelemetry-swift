"""Hash the animated images an app bundles, or the images a ZIM archive serves, into a local asset store, for
replays of the eval's runs.

The SDK sends an animated image's SHA-256 as `ai.h`, and a web page's custom-scheme image's as an `otel.asset`
event; the viewer fetches `<store>/<h>.<ext>` through `--assets`, `OTEL_SESSION_REPLAY_ASSETS` or the element's
`assets`. This reads the Revyl build artifact the runs installed, or the ZIM archive Kiwix served, so the hashes
match the bytes on the device, and copies each animated GIF, WebP or APNG, or each image in the ZIM, into the
store, as `<h>` and `<h>.<ext>`, with an `index.json` naming where it came from and its MIME type. Eval only:
nothing is uploaded.

    asset_store.py --build <revyl build version id> --out <store dir>
    asset_store.py --app <Some.app dir or .zip> --out <store dir>
    asset_store.py --zim <archive.zim or its URL> --out <store dir>
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import sys
import tempfile
import urllib.request
import zipfile
from collections.abc import Iterator
from pathlib import Path

BACKEND_URL: str = os.environ.get("REVYL_BACKEND_URL", "https://backend.revyl.ai")
EXTENSIONS: dict[str, str] = {"image/gif": "gif", "image/webp": "webp", "image/apng": "png"}
# The viewer's names for a web page's image types; keep in step with EXTENSIONS in packages/core/src/web.ts.
WEB_EXTENSIONS: dict[str, str] = {
    "image/png": "png", "image/jpeg": "jpg", "image/gif": "gif", "image/webp": "webp", "image/svg+xml": "svg",
    "image/avif": "avif", "image/x-icon": "ico", "image/vnd.microsoft.icon": "ico", "image/bmp": "bmp",
}


def animated_mime_type(data: bytes) -> str | None:
    """The MIME type of `data` when it is an image with more than one frame, else None."""
    if data[:4] == b"GIF8":
        return "image/gif" if gif_frame_count(data) > 1 else None
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp" if b"ANIM" in data[12:4096] else None
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        idat = data.find(b"IDAT")
        return "image/apng" if 0 <= data.find(b"acTL") < (idat if idat >= 0 else len(data)) else None
    return None


def gif_frame_count(data: bytes) -> int:
    """Image descriptors in a GIF, walking its blocks so pixel data that happens to hold 0x2C is skipped."""
    if len(data) < 13:
        return 0
    at = 13
    if data[10] & 0x80:
        at += 3 * (1 << ((data[10] & 7) + 1))
    frames = 0

    def skip_sub_blocks(i: int) -> int:
        while i < len(data) and data[i]:
            i += data[i] + 1
        return i + 1

    while at < len(data):
        block = data[at]
        if block == 0x3B:
            break
        if block == 0x21:
            at = skip_sub_blocks(at + 2)
        elif block == 0x2C:
            frames += 1
            flags = data[at + 9] if at + 9 < len(data) else 0
            at += 10
            if flags & 0x80:
                at += 3 * (1 << ((flags & 7) + 1))
            at = skip_sub_blocks(at + 1)
        else:
            break
    return frames


def artifact_files(app: Path) -> Iterator[tuple[str, bytes]]:
    """(path inside the app, bytes) for each file that could be an animated image."""
    suffixes = (".gif", ".webp", ".png", ".apng")
    if zipfile.is_zipfile(app):
        with zipfile.ZipFile(app) as archive:
            for info in archive.infolist():
                if not info.is_dir() and info.filename.lower().endswith(suffixes):
                    yield info.filename, archive.read(info)
        return
    for path in sorted(app.rglob("*")):
        if path.is_file() and path.name.lower().endswith(suffixes):
            yield str(path.relative_to(app)), path.read_bytes()


def zim_files(zim: Path) -> Iterator[tuple[str, bytes, str]]:
    """(entry path, bytes, MIME type) for each image a ZIM archive serves, as Kiwix's URL scheme handler serves it."""
    from libzim.reader import Archive

    archive = Archive(str(zim))
    for entry_id in range(archive.all_entry_count):
        entry = archive.get_entry_by_id(entry_id)
        if entry.is_redirect:
            continue
        item = entry.get_item()
        mime_type = item.mimetype.split(";")[0].strip().lower()
        if mime_type in WEB_EXTENSIONS:
            yield entry.path, bytes(item.content), mime_type


def download(url: str, into: Path) -> Path:
    target = into / (Path(url.split("?")[0]).name or "archive.zim")
    request = urllib.request.Request(url, headers={"User-Agent": "otel-session-replay-eval"})
    with urllib.request.urlopen(request, timeout=600) as response, target.open("wb") as out:
        shutil.copyfileobj(response, out)
    return target


def download_build(version_id: str, into: Path) -> Path:
    """Downloads a Revyl build version's artifact with REVYL_API_KEY."""
    request = urllib.request.Request(f"{BACKEND_URL}/api/v1/apps/builds/{version_id}?include_download_url=true",
                                     headers={"Authorization": f"Bearer {os.environ['REVYL_API_KEY']}", "User-Agent": "otel-session-replay-eval"})
    with urllib.request.urlopen(request, timeout=60) as response:
        download_url = json.load(response)["download_url"]
    target = into / "artifact"
    with urllib.request.urlopen(download_url, timeout=600) as response, target.open("wb") as out:
        shutil.copyfileobj(response, out)
    return target


def build_store(files: Iterator[tuple[str, bytes, str, str]], out: Path) -> dict[str, dict[str, object]]:
    """Writes each (path, bytes, MIME type, extension) into the store as `<h>` and `<h>.<ext>`, and indexes it."""
    out.mkdir(parents=True, exist_ok=True)
    index_path = out / "index.json"
    index: dict[str, dict[str, object]] = json.loads(index_path.read_text()) if index_path.exists() else {}
    for name, data, mime_type, extension in files:
        digest = hashlib.sha256(data).hexdigest()
        (out / f"{digest}.{extension}").write_bytes(data)
        (out / digest).write_bytes(data)
        index[digest] = {"path": name, "bytes": len(data), "mt": mime_type}
    index_path.write_text(json.dumps(index, indent=1, sort_keys=True) + "\n")
    return index


def animated_files(app: Path) -> Iterator[tuple[str, bytes, str, str]]:
    for name, data in artifact_files(app):
        mime_type = animated_mime_type(data)
        if mime_type:
            yield name, data, mime_type, EXTENSIONS[mime_type]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--build", help="Revyl build version id")
    source.add_argument("--app", type=Path, help="an .app directory or zipped .app")
    source.add_argument("--zim", help="a ZIM archive, or its URL, whose images Kiwix served")
    parser.add_argument("--out", type=Path, required=True, help="the asset store directory")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as scratch:
        if args.zim:
            zim = download(args.zim, Path(scratch)) if "://" in args.zim else Path(args.zim)
            files = ((name, data, mime_type, WEB_EXTENSIONS[mime_type]) for name, data, mime_type in zim_files(zim))
        else:
            files = animated_files(args.app if args.app else download_build(args.build, Path(scratch)))
        index = build_store(files, args.out)
    for digest, entry in sorted(index.items(), key=lambda item: str(item[1]["path"])):
        print(f"{digest}  {entry['mt']}  {entry['bytes']:>9}  {entry['path']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
