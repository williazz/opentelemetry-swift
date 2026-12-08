#!/usr/bin/env bash
# Clones My FIRE Number at the pinned commit into <app-dir>, resets its tracked files, applies
# sdk.patch and copies eval/bootstrap (the SessionReplayBootstrap framework's source) to
# <app-dir>/session-replay-bootstrap with its SDK revision set to <sdk-revision> (default:
# pin.json's sdk_revision). Safe to rerun: an existing checkout is reused; ignored files and
# .revyl/ are kept.
#
#   ./apply.sh <app-dir> [<sdk-revision>]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
bootstrap="$(cd "$here/../../bootstrap" && pwd)"
app_dir="${1:?usage: apply.sh <app-dir> [<sdk-revision>]}"
pin() { python3 -c "import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])" "$here/pin.json" "$1"; }
repo="$(pin repo)"
commit="$(pin commit)"
sdk_revision="${2:-$(pin sdk_revision)}"
[[ "$sdk_revision" =~ ^[0-9a-f]{40}$ ]] || { echo "sdk revision must be a full 40-character SHA" >&2; exit 2; }

if [[ ! -d "$app_dir/.git" ]]; then
  git clone --filter=blob:none --no-checkout "$repo" "$app_dir"
fi
cd "$app_dir"
if [[ "$(git rev-parse HEAD 2>/dev/null)" != "$commit" ]]; then
  git fetch --quiet origin "$commit" 2>/dev/null || true
fi
git checkout --quiet --force --detach "$commit"
git clean -fdq -e .revyl
git apply "$here/sdk.patch"

mkdir -p session-replay-bootstrap
cp -R "$bootstrap/Package.swift" "$bootstrap/Sources" "$bootstrap/build-xcframework.sh" session-replay-bootstrap/
SDK_REVISION="$sdk_revision" perl -pi -e 's/(revision: ")[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' session-replay-bootstrap/Package.swift
grep -q "revision: \"$sdk_revision\"" session-replay-bootstrap/Package.swift || { echo "failed to set the SDK revision" >&2; exit 1; }
echo "My FIRE Number $commit with OpenTelemetry Swift $sdk_revision in $app_dir"
