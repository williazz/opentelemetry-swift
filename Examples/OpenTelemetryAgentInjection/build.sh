#!/usr/bin/env bash
# Builds OpenTelemetryAgentInjectable.framework for the iOS simulator into <out dir>.
#
#   ./build.sh <out dir>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="${1:?usage: build.sh <out dir>}"
derived="${DERIVED_DATA:-$HOME/otel-agent-injection-dd}"
cd "$here"
xcodebuild -scheme OpenTelemetryAgentInjection -configuration Release -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$derived" \
  CODE_SIGNING_ALLOWED=NO build -quiet
mkdir -p "$out"
rm -rf "$out/OpenTelemetryAgentInjectable.framework"
cp -R "$derived/Build/Products/Release-iphonesimulator/PackageFrameworks/OpenTelemetryAgentInjectable.framework" "$out/"
codesign --force --sign - "$out/OpenTelemetryAgentInjectable.framework"
echo "$out/OpenTelemetryAgentInjectable.framework/OpenTelemetryAgentInjectable"
