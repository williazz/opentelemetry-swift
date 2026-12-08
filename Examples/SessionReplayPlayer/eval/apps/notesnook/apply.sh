#!/usr/bin/env bash
# Checks out Notesnook at pin.json's commit in <app-dir>, adds the SDK to the iOS app with sdk.patch,
# pins the SDK package to <sdk-revision> (default: pin.json's sdk_revision) and copies revylignore to
# .revylignore. Safe to run again: tracked files are reset and untracked ones removed (ignored ones,
# such as node_modules and .revyl/, stay).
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
if [ "$(git -C "$app_dir" rev-parse -q --verify HEAD 2>/dev/null || true)" != "$commit" ]; then
  git -C "$app_dir" fetch -q --depth 1 origin "$commit"
fi
git -C "$app_dir" checkout -q --force --detach "$commit"
git -C "$app_dir" clean -q -fd -e .revyl/ -e .revylignore
git -C "$app_dir" apply "$here/sdk.patch"
cp "$here/revylignore" "$app_dir/.revylignore"

project="$app_dir/apps/mobile/ios/Notesnook.xcodeproj/project.pbxproj"
python3 - "$project" "$sdk_revision" <<'PY'
import re, sys
path, revision = sys.argv[1], sys.argv[2]
text = open(path).read()
pattern = r'(repositoryURL = "https://github\.com/williazz/opentelemetry-swift\.git";\s*requirement = \{\s*kind = revision;\s*revision = )[0-9a-f]{40}(;)'
text, count = re.subn(pattern, lambda m: m.group(1) + revision + m.group(2), text)
if count != 1:
    sys.exit(f"expected one opentelemetry-swift package reference in {path}, found {count}")
open(path, "w").write(text)
PY
echo "Notesnook $commit with opentelemetry-swift $sdk_revision in $app_dir"
