#!/usr/bin/env bash
# Usage: apply.sh <app-dir> [sdk-revision]
# Clones Potato Game at pin.json's commit into <app-dir> (or reuses a clone there), resets its tracked
# files to that commit, applies sdk.patch and pins the OpenTelemetry Swift package to
# <sdk-revision> (default: pin.json's sdk_revision). Safe to rerun; untracked files such as
# .revyl/ and build/ are kept.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
app_dir=${1:?usage: apply.sh <app-dir> [sdk-revision]}
pin() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$here/pin.json" "$1"; }
repo=$(pin repo)
commit=$(pin commit)
sdk_revision=${2:-$(pin sdk_revision)}
[[ $sdk_revision =~ ^[0-9a-f]{40}$ ]] || { echo "sdk-revision must be a 40-hex commit: $sdk_revision" >&2; exit 2; }

[[ -d $app_dir/.git ]] || git clone --quiet "$repo" "$app_dir"
git -C "$app_dir" cat-file -e "$commit^{commit}" 2>/dev/null || git -C "$app_dir" fetch --quiet origin "$commit"
git -C "$app_dir" checkout --quiet --force --detach "$commit"
rm -f "$app_dir/PotatoGame/SessionReplayTelemetry.swift"
git -C "$app_dir" apply "$here/sdk.patch"

python3 - "$app_dir" "$sdk_revision" <<'PY'
import os, re, sys
app_dir, revision = sys.argv[1:]
path = f"{app_dir}/PotatoGame.xcodeproj/project.pbxproj"
text = open(path).read()
pattern = r'(repositoryURL = "https://github.com/williazz/opentelemetry-swift";\s*requirement = \{\s*kind = revision;\s*revision = )[0-9a-f]{40};'
text, count = re.subn(pattern, rf"\g<1>{revision};", text)
assert count == 1, "opentelemetry-swift package reference not found"
open(path, "w").write(text)
resolved = f"{app_dir}/PotatoGame.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
if os.path.exists(resolved):
    text = open(resolved).read()
    pattern = r'("location" : "https://github.com/williazz/opentelemetry-swift(?:\.git)?",\s*"state" : \{\s*"revision" : ")[0-9a-f]{40}"'
    text = re.sub(pattern, rf'\g<1>{revision}"', text)
    open(resolved, "w").write(text)
PY
echo "Potato Game $commit with SDK $sdk_revision in $app_dir"
