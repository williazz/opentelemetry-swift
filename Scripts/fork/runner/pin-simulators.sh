#!/bin/bash
# usage: ./pin-simulators.sh
# Runs on a runner Mac while its runner is idle: it shuts down and deletes simulators.
set -euo pipefail

# The workflows pick the first device of the newest runtime that has devices. Match
# GitHub's macos-26 image, whose newest simulators are 26.5: on the 27 runtimes,
# iOS rejects the integration suite's content-available-only push (UNErrorDomain 1401),
# visionOS's CADisplayLink never ticks in DisplayLinkFirstFrameReaderTests, and the
# AppHang hang tests time out on iOS and watchOS. So install the 26.5 runtimes, give
# each a device, and delete every 27 device.
xcrun simctl shutdown all >/dev/null 2>&1 || true
for platform in iOS tvOS watchOS visionOS; do
  runtime_platform=$platform
  [ "$platform" = visionOS ] && runtime_platform=xrOS
  runtime=com.apple.CoreSimulator.SimRuntime.$runtime_platform-26-5
  if ! xcrun simctl list runtimes -j | jq -e --arg rt "$runtime" '.runtimes[] | select(.identifier == $rt)' >/dev/null; then
    # Xcode 26.6 refuses tvOS 26.5 by version ("not available for download"), while
    # Xcode 27.2 downloads every 26.5 runtime; prefer the newest Xcode on the Mac.
    newest=$(ls -d /Applications/.xcodes/Xcode_27*.app /Applications/Xcode_27*.app 2>/dev/null | head -1)
    DEVELOPER_DIR=${newest:+$newest/Contents/Developer} \
      xcodebuild -downloadPlatform "$platform" -buildVersion 26.5
  fi
  if [ "$(xcrun simctl list devices -j | jq --arg rt "$runtime" '.devices[$rt] // [] | length')" = 0 ]; then
    case $platform in
      iOS) device="iPhone 17 Pro" ;;
      tvOS) device="Apple TV 4K (3rd generation)" ;;
      watchOS) device="Apple Watch Series 11 (46mm)" ;;
      visionOS) device="Apple Vision Pro" ;;
    esac
    xcrun simctl create "$device" "$device" "$runtime" >/dev/null
  fi
done
for runtime in $(xcrun simctl list runtimes -j | jq -r '.runtimes[] | select(.version | startswith("27")) | .identifier'); do
  for udid in $(xcrun simctl list devices -j | jq -r --arg rt "$runtime" '.devices[$rt][]?.udid'); do
    xcrun simctl delete "$udid"
  done
done
