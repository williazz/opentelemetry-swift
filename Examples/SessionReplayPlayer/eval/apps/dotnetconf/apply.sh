#!/usr/bin/env bash
# Checks out the .NET Conf app at pin.json's commit in <app-dir>, applies sdk.patch (the iOS
# AppDelegate calls replay_start; the csproj links replay-shim/ReplayShim.xcframework), copies
# ReplayShim/ to <app-dir>/replay-shim and pins its SDK package to <sdk-revision> (default:
# pin.json's sdk_revision). Safe to run again.
#
#   ./apply.sh <app-dir> [<sdk-revision>]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
app_dir="${1:?usage: apply.sh <app-dir> [<sdk-revision>]}"
pin() { python3 -c "import json,sys; print(json.load(open('$here/pin.json'))[sys.argv[1]])" "$1"; }
repo="$(pin repo)"
commit="$(pin commit)"
sdk_revision="${2:-$(pin sdk_revision)}"
[[ "$sdk_revision" =~ ^[0-9a-f]{40}$ ]] || { echo "sdk-revision must be a full commit SHA" >&2; exit 2; }

if [ ! -d "$app_dir/.git" ]; then
  git init -q "$app_dir"
  git -C "$app_dir" remote add origin "$repo"
fi
git -C "$app_dir" fetch -q --depth 1 origin "$commit"
git -C "$app_dir" checkout -q --force --detach "$commit"
git -C "$app_dir" clean -q -ffdx -e .revyl/
git -C "$app_dir" apply "$here/sdk.patch"

mkdir -p "$app_dir/replay-shim"
cp -R "$here/ReplayShim/." "$app_dir/replay-shim/"
python3 - "$app_dir/replay-shim/Package.swift" "$sdk_revision" <<'PY'
import re, sys
path, revision = sys.argv[1], sys.argv[2]
text = open(path).read()
pattern = r'(\.package\(url: "https://github\.com/williazz/opentelemetry-swift\.git", revision: ")[0-9a-f]{40}(")'
text, count = re.subn(pattern, lambda m: m.group(1) + revision + m.group(2), text)
if count != 1:
    sys.exit(f"expected one opentelemetry-swift package reference in {path}, found {count}")
open(path, "w").write(text)
PY
echo ".NET Conf $commit with opentelemetry-swift $sdk_revision in $app_dir"
