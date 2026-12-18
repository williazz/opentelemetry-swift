#!/bin/bash
set -eu
cd "$(dirname "$0")"
xcodegen generate
xcodebuild -scheme MainGate -configuration Release -sdk "${1:-iphonesimulator}" \
  -destination "generic/platform=${2:-iOS Simulator}" -derivedDataPath "$PWD/out" \
  -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO build
