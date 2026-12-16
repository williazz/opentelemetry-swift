#!/usr/bin/env bash
# Builds the eval apps for a physical iPhone (iphoneos, Release, unsigned) with the SDK at $SDK.
#   SDK=<40-hex> ./build-device.sh <work-dir> wiki kc bw
set -uo pipefail
work="${1:?usage: build-device.sh <work-dir> <app>...}"; shift
SDK=${SDK:?set SDK to a full commit SHA}
A="$(cd "$(dirname "$0")/../../eval/apps" && pwd)"
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$work/out" "$work/logs"
common="-configuration Release -sdk iphoneos -destination generic/platform=iOS ARCHS=arm64 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO -skipPackagePluginValidation -skipMacroValidation"
build_wiki() {
  "$A/wikipedia/apply.sh" "$work/wikipedia" "$SDK" && cd "$work/wikipedia" &&
  { git apply --reverse --check "$here/wikipedia-container-fallback.patch" 2>/dev/null || git apply "$here/wikipedia-container-fallback.patch"; } &&
  xcodebuild -project Wikipedia.xcodeproj -scheme Wikipedia $common -derivedDataPath "$work/dd-wiki" WMF_APP_GROUP_IDENTIFIER=group.com.revyl.dogfood.wikipedia build &&
  rm -rf "$work/out/Wikipedia.app" && cp -R "$work/dd-wiki/Build/Products/Release-iphoneos/Wikipedia.app" "$work/out/"
}
build_kc() {
  "$A/kotlinconf/apply.sh" "$work/kotlinconf" "$SDK" && cd "$work/kotlinconf" &&
  { test -x ~/jdk21/Contents/Home/bin/java || (mkdir -p ~/jdk21 && curl -fsSL "https://api.adoptium.net/v3/binary/latest/21/ga/mac/aarch64/jdk/hotspot/normal/eclipse" | tar xz -C ~/jdk21 --strip-components 1); } &&
  export JAVA_HOME="$HOME/jdk21/Contents/Home" PATH="$HOME/jdk21/Contents/Home/bin:$PATH" &&
  xcodebuild -workspace app/iosApp/KotlinConf.xcworkspace -scheme KotlinConfAppScheme $common -derivedDataPath "$work/dd-kc" build &&
  rm -rf "$work/out/KotlinConf.app" && cp -R "$work/dd-kc/Build/Products/Release-iphoneos/KotlinConf.app" "$work/out/"
}
build_bw() {
  "$A/bluewallet/apply.sh" "$work/bluewallet" "$SDK" && cd "$work/bluewallet" && npm ci && (cd ios && pod install) &&
  cd ios && xcodebuild -workspace BlueWallet.xcworkspace -scheme BlueWallet $common -derivedDataPath "$work/dd-bw" build &&
  rm -rf "$work/out/BlueWallet.app" && cp -R "$work/dd-bw/Build/Products/Release-iphoneos/BlueWallet.app" "$work/out/"
}
for b in "$@"; do
  echo "=== $b start $(date -u +%T)"
  ( "build_$b" ) > "$work/logs/$b.log" 2>&1; echo "=== $b rc=$? $(date -u +%T)"
done
