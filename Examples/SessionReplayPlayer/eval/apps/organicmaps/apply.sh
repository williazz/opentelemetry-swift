#!/usr/bin/env bash
# Usage: apply.sh <app-dir> [<sdk-revision>]
# Checks out Organic Maps at pin.json's commit into <app-dir> (or reuses it), resets the files
# sdk.patch touches, applies sdk.patch, sets the OpenTelemetry Swift revision (default: pin.json's),
# and writes the two untracked files the Revyl cloud build needs: .revyl/submodules.txt (the 3party
# submodule pins, which `revyl build` does not upload) and .revylignore. Rerunning it is safe.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app_dir="${1:?usage: apply.sh <app-dir> [<sdk-revision>]}"
pin() { python3 -c "import json,sys; print(json.load(open('$here/pin.json'))[sys.argv[1]])" "$1"; }
repo="$(pin repo)"
commit="$(pin commit)"
sdk_revision="${2:-$(pin sdk_revision)}"

if [[ ! -d "$app_dir/.git" ]]; then
  # The full repository with history is ~10 GB; one commit without submodules is ~550 MB.
  git init -q "$app_dir"
  git -C "$app_dir" remote add origin "$repo"
fi
cd "$app_dir"
if [[ "$(git rev-parse -q --verify HEAD 2>/dev/null || true)" != "$commit" ]]; then
  git fetch -q --depth 1 --filter=blob:none origin "$commit"
  git checkout -q --detach "$commit"
fi

pbxproj=iphone/Maps/Maps.xcodeproj/project.pbxproj
delegate=iphone/Maps/Core/AppDelegate/MapsAppDelegate.mm
telemetry=iphone/Maps/Core/AppDelegate/ReplayTelemetry.swift
git checkout -q -- "$pbxproj" "$delegate"
rm -f "$telemetry"
git apply "$here/sdk.patch"

SDK_REVISION="$sdk_revision" perl -0pi -e \
  's/(williazz\/opentelemetry-swift\.git";\s*requirement = \{\s*kind = revision;\s*revision = )[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' \
  "$pbxproj"
grep -q "revision = $sdk_revision;" "$pbxproj" || { echo "failed to set the SDK revision" >&2; exit 1; }

# 3party/ submodules at the pinned commit's gitlinks; tools/ submodules (kothic, osmctools, twine)
# only regenerate data the repository already commits, so the iOS build skips them.
mkdir -p .revyl
git config -f .gitmodules --get-regexp '\.path$' | while read -r key path; do
  name="${key#submodule.}"; name="${name%.path}"
  [[ "$path" == 3party/* ]] || continue
  echo "$path $(git config -f .gitmodules "submodule.$name.url") $(git ls-tree HEAD "$path" | awk '{print $3}')"
done > .revyl/submodules.txt
cp "$here/revylignore" .revylignore

echo "Organic Maps $commit with OpenTelemetry Swift $sdk_revision in $app_dir"
