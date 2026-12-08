#!/usr/bin/env bash
# Clones OSS Weather at the pin into <app-dir>, applies sdk.patch and sets the SDK revision.
#   eval/apps/oss-weather/apply.sh <app-dir> [sdk-revision]
# The app-tools submodule is vendored as plain files, because revyl build uploads only tracked and
# unignored files and the runner has no .git to init it from. .revyl/ and node_modules are kept.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app_dir="$1"
pin="$here/pin.json"
repo="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["repo"])' "$pin")"
commit="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["commit"])' "$pin")"
sdk_revision="${2:-$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["sdk_revision"])' "$pin")}"
[[ "$sdk_revision" =~ ^[0-9a-f]{40}$ ]] || { echo "sdk revision must be a full SHA" >&2; exit 1; }

if [[ ! -d "$app_dir/.git" ]]; then
  git clone --filter=blob:none --no-checkout "$repo" "$app_dir"
fi
cd "$app_dir"
git fetch --quiet origin "$commit" 2>/dev/null || true
git checkout --quiet --force --detach "$commit"
git clean -fdq -e .revyl -e node_modules
rm -rf tools
git checkout --quiet -- .gitmodules
git -c protocol.file.allow=always submodule update --init --quiet tools
rm -f tools/.git
git rm --quiet --cached tools
git apply "$here/sdk.patch"

SDK_REVISION="$sdk_revision" perl -pi -e \
  "s/version: '#[0-9a-f]{40}'/version: '#\$ENV{SDK_REVISION}'/" nativescript.config.js
grep -q "version: '#$sdk_revision'" nativescript.config.js || { echo "failed to set the SDK revision" >&2; exit 1; }
echo "OSS Weather $commit with OpenTelemetry Swift $sdk_revision in $app_dir"
