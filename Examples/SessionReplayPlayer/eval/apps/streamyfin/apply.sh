#!/usr/bin/env bash
# Checks out Streamyfin at pin.json's commit in <app-dir>, applies sdk.patch (the sessionReplay
# Expo config plugin and its Swift setup file) and pins the plugin's opentelemetry-swift revision to
# <sdk-revision> (default: pin.json's sdk_revision). Safe to rerun: tracked files are reset and
# untracked ones removed (ignored ones, such as node_modules and .revyl, stay), and the ignored
# ios/ is deleted so the next expo prebuild regenerates it with the current revision.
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
git -C "$app_dir" clean -q -fd -e .revyl/
git -C "$app_dir" apply "$here/sdk.patch"
sed -i.bak -E "s/\"sdkRevision\": \"[0-9a-f]{40}\"/\"sdkRevision\": \"$sdk_revision\"/" "$app_dir/app.json"
rm "$app_dir/app.json.bak"
grep -q "\"sdkRevision\": \"$sdk_revision\"" "$app_dir/app.json"
rm -rf "$app_dir/ios"
echo "Streamyfin $commit with opentelemetry-swift $sdk_revision in $app_dir"
