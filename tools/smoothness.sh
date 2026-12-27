#!/bin/zsh
# Measures how smoothly the app scrolls on a real iPhone. Unlock the phone first.
#   tools/smoothness.sh <device id>
# It installs an optimized build that scrolls by itself, prints the numbers and quits.
# Install the normal app again afterwards.
set -eo pipefail
cd "${0:A:h}/.."
device=${1:?device id}
xcodebuild -project WildFare.xcodeproj -scheme WildFare -configuration Release \
  -destination 'generic/platform=iOS' -allowProvisioningUpdates -derivedDataPath build-smooth \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=SMOOTHNESS' build | grep -E 'error:|BUILD'
xcrun devicectl device install app --device $device build-smooth/Build/Products/Release-iphoneos/WildFare.app >/dev/null
xcrun devicectl device process launch --console --terminate-existing --device $device dev.wildfare.app | grep --line-buffered SMOOTH
