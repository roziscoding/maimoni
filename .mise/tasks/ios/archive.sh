#!/usr/bin/env bash
#MISE description="Archive the native app and export its signed IPA for TestFlight"
#MISE dir="{{config_root}}/apps/ios"
set -euo pipefail

archive="$RUNNER_TEMP/Maimoni.xcarchive"
xcodebuild -project Maimoni.xcodeproj -scheme Maimoni -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" \
  -onlyUsePackageVersionsFromResolvedFile \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$CODE" archive
xcodebuild -exportArchive -archivePath "$archive" \
  -exportOptionsPlist "$EXPORT_OPTIONS_PLIST" -exportPath "$RUNNER_TEMP/ipa"
