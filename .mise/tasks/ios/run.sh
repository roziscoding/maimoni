#!/usr/bin/env bash
#MISE description="Build and launch the debug app on an iPhone simulator"
#MISE dir="{{config_root}}/apps/ios"
set -euo pipefail

device=${1:-${IOS_SIMULATOR_UDID:-}}
if [[ -z $device ]]; then
  device=$(xcrun simctl list devices available -j | bun -e '
    const runtimes = (await Bun.stdin.json()).devices
    const phones = Object.entries(runtimes)
      .filter(([key]) => Number(key.match(/\.iOS-(\d+)/)?.[1]) >= 26)
      .flatMap(([, list]) => list).filter(d => d.deviceTypeIdentifier.includes(".iPhone-"))
    console.log((phones.find(d => d.state === "Booted") ?? phones.at(-1))?.udid ?? "")
  ')
fi
: "${device:?No iPhone simulator with iOS 26 or later available}"
app=ninja.roz.maimoni
if [[ -n ${MAIMONI_PREVIEW:-} ]]; then
  app+=.preview
  export SIMCTL_CHILD_MAIMONI_PREVIEW="$MAIMONI_PREVIEW"
fi
xcodebuild -project Maimoni.xcodeproj -scheme Maimoni -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath DerivedData \
  -onlyUsePackageVersionsFromResolvedFile PRODUCT_BUNDLE_IDENTIFIER="$app" build
xcrun simctl bootstatus "$device" -b
open -a Simulator --args -CurrentDeviceUDID "$device"
xcrun simctl install "$device" DerivedData/Build/Products/Debug-iphonesimulator/Maimoni.app
xcrun simctl launch --terminate-running-process "$device" "$app"
