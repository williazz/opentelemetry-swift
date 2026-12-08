#!/usr/bin/env bash
# Builds SessionReplayBootstrap.xcframework, a dynamic framework that statically links the
# OpenTelemetry Swift SDK and exports session_replay_bootstrap_start(), into <out-dir>.
# Needs macOS with Xcode 26 or later. SDK_REVISION (a full SHA) overrides Package.swift's pin;
# PLATFORMS lists "simulator", "device" or both (default both); SIMULATOR_ARCHS defaults to arm64.
#
#   ./build-xcframework.sh <out-dir>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
out_dir="${1:?usage: build-xcframework.sh <out-dir>}"
mkdir -p "$out_dir"
out_dir="$(cd "$out_dir" && pwd)"
platforms="${PLATFORMS:-simulator device}"
simulator_archs="${SIMULATOR_ARCHS:-arm64}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp -R "$here/Package.swift" "$here/Sources" "$work/"
if [[ -n "${SDK_REVISION:-}" ]]; then
  [[ "$SDK_REVISION" =~ ^[0-9a-f]{40}$ ]] || { echo "SDK_REVISION must be a full 40-character SHA" >&2; exit 2; }
  perl -pi -e 's/(revision: ")[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' "$work/Package.swift"
fi
grep -o 'revision: "[0-9a-f]*"' "$work/Package.swift"

frameworks=()
for platform in $platforms; do
  case "$platform" in
    simulator) destination="generic/platform=iOS Simulator"; sdk_dir=Release-iphonesimulator; archs="$simulator_archs" ;;
    device) destination="generic/platform=iOS"; sdk_dir=Release-iphoneos; archs=arm64 ;;
    *) echo "unknown platform $platform" >&2; exit 2 ;;
  esac
  (cd "$work" && xcodebuild -scheme SessionReplayBootstrap -configuration Release -destination "$destination" \
    -derivedDataPath "$work/dd" -skipPackagePluginValidation -skipMacroValidation \
    ARCHS="$archs" ONLY_ACTIVE_ARCH=NO SKIP_INSTALL=NO CODE_SIGNING_ALLOWED=NO build -quiet)
  products="$work/dd/Build/Products/$sdk_dir"
  framework="$products/PackageFrameworks/SessionReplayBootstrap.framework"
  [[ -f "$framework/SessionReplayBootstrap" ]] || { echo "no framework binary in $framework" >&2; find "$products" -maxdepth 2 >&2; exit 1; }
  # SwiftPM resource bundles of the dependencies (privacy manifests) go inside the framework,
  # where their generated Bundle.module accessors look.
  find "$products" -maxdepth 1 -name '*.bundle' -exec cp -R {} "$framework/" \;
  if [[ ! -f "$framework/Info.plist" ]]; then
    /usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string SessionReplayBootstrap" \
      -c "Add :CFBundleIdentifier string io.opentelemetry.SessionReplayBootstrap" \
      -c "Add :CFBundlePackageType string FMWK" -c "Add :CFBundleShortVersionString string 1.0" \
      -c "Add :CFBundleVersion string 1" -c "Add :MinimumOSVersion string 15.0" "$framework/Info.plist"
  fi
  nm -gU "$framework/SessionReplayBootstrap" | grep -q '_session_replay_bootstrap_start' \
    || { echo "session_replay_bootstrap_start is not exported" >&2; exit 1; }
  frameworks+=(-framework "$framework")
done

rm -rf "$out_dir/SessionReplayBootstrap.xcframework"
xcodebuild -create-xcframework "${frameworks[@]}" -output "$out_dir/SessionReplayBootstrap.xcframework"
echo "built $out_dir/SessionReplayBootstrap.xcframework"
