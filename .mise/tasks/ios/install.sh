#!/usr/bin/env bash
#MISE description="Build and install a signed iPhone release on the specified device"
#MISE dir="{{config_root}}/apps/ios"
#MISE depends=["ios:keychain"]
set -euo pipefail
device=${1:?Usage: mise run ios:install <device-id>}
xcodebuild -project Maimoni.xcodeproj -scheme Maimoni -configuration Release \
  -destination "platform=iOS,id=$device" -derivedDataPath DerivedData \
  -onlyUsePackageVersionsFromResolvedFile -allowProvisioningUpdates build
xcrun devicectl device install app --device "$device" DerivedData/Build/Products/Release-iphoneos/Maimoni.app
