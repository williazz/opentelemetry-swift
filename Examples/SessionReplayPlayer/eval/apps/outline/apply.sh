#!/usr/bin/env bash
# Clones the Outline client at the pin into <app-dir>, applies sdk.patch and sets the SDK revision.
#   eval/apps/outline/apply.sh <app-dir> [sdk-revision] [web-views]
# With `web-views` (an SDK revision that has SessionReplayConfig.capturesWebViews, such as
# dev/session-replay-webview 1767ed55), the app reads capturesWebViews from SESSION_REPLAY_WEB_VIEWS.
# `web-views-budget` also reads webViewBytesPerMinute from SESSION_REPLAY_WEB_VIEW_BYTES_PER_MIN (a
# diagnostic build; the measured `on` arm uses `web-views` and the SDK's 1 MB default).
# The patch edits Outline's own sources (OutlineAppleLib, which the Xcode workspace links by path, and
# xcode/, which `cordova/setup` rsyncs over the generated platforms/ios), so it survives cordova prepare.
# .revyl/ and node_modules are kept. Rerunning it is safe.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app_dir="$1"
pin="$here/pin.json"
field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$pin" "$1"; }
repo="$(field repo)"
commit="$(field commit)"
sdk_revision="${2:-$(field sdk_revision)}"
web_views="${3:-}"
[[ "$sdk_revision" =~ ^[0-9a-f]{40}$ ]] || { echo "sdk revision must be a full SHA" >&2; exit 1; }

if [[ ! -d "$app_dir/.git" ]]; then
  git clone --filter=blob:none --no-checkout "$repo" "$app_dir"
fi
cd "$app_dir"
git fetch --quiet origin "$commit" 2>/dev/null || true
git checkout --quiet --force --detach "$commit"
git clean -fdq -e .revyl -e node_modules
git apply "$here/sdk.patch"

package=client/src/cordova/apple/OutlineAppleLib/Package.swift
telemetry=client/src/cordova/apple/OutlineAppleLib/Sources/OutlineReplay/ReplayTelemetry.swift
SDK_REVISION="$sdk_revision" perl -pi -e \
  's/(williazz\/opentelemetry-swift\.git", revision: ")[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' "$package"
grep -q "revision: \"$sdk_revision\"" "$package" || { echo "failed to set the SDK revision" >&2; exit 1; }
if [[ "$web_views" == "web-views" ]]; then
  perl -pi -e 's/recordsTouches: touches\)/recordsTouches: touches,\n                                   capturesWebViews: setting("SESSION_REPLAY_WEB_VIEWS") == "on")/' "$telemetry"
  grep -q capturesWebViews "$telemetry" || { echo "failed to add capturesWebViews" >&2; exit 1; }
elif [[ "$web_views" == "web-views-budget" ]]; then
  perl -pi -e 's/recordsTouches: touches\)/recordsTouches: touches,\n                                   capturesWebViews: setting("SESSION_REPLAY_WEB_VIEWS") == "on",\n                                   webViewBytesPerMinute: setting("SESSION_REPLAY_WEB_VIEW_BYTES_PER_MIN").flatMap(Int.init) ?? 1_000_000)/' "$telemetry"
  grep -q webViewBytesPerMinute "$telemetry" || { echo "failed to add webViewBytesPerMinute" >&2; exit 1; }
fi
echo "Outline $commit with OpenTelemetry Swift $sdk_revision${web_views:+ ($web_views)} in $app_dir"
