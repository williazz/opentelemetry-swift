#!/usr/bin/env bash
# Checks out KotlinConf at pin.json's commit in <app-dir>, adds the SDK with sdk.patch, adds Compose
# capture with compose.patch and the fork's compose/opentelemetry-session-replay at <sdk-revision>
# (copied into third_party/ for the app's Gradle composite build), and pins the SDK package to
# <sdk-revision> (default: pin.json's sdk_revision). Safe to run again.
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
git -C "$app_dir" clean -q -fdx -e .revyl/
git -C "$app_dir" apply "$here/sdk.patch"
git -C "$app_dir" apply "$here/compose.patch"
mkdir -p "$app_dir/third_party"
curl -fsSL "https://codeload.github.com/williazz/opentelemetry-swift/tar.gz/$sdk_revision" |
  tar xz -C "$app_dir/third_party" --strip-components 2 "opentelemetry-swift-$sdk_revision/compose/opentelemetry-session-replay"
mv "$app_dir/third_party/opentelemetry-session-replay" "$app_dir/third_party/opentelemetry-session-replay-compose"

project="$app_dir/app/iosApp/KotlinConf.xcodeproj/project.pbxproj"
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
echo "KotlinConf $commit with opentelemetry-swift $sdk_revision and Compose capture in $app_dir"
