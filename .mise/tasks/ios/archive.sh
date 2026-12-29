#!/usr/bin/env bash
#MISE description="Archive the native app and export its signed IPA for TestFlight"
#MISE dir="{{config_root}}/apps/ios"
#MISE depends=["ios:keychain"]
set -euo pipefail

RUNNER_TEMP=${RUNNER_TEMP:-"$PWD/DerivedData"}
export_options=${1:-${EXPORT_OPTIONS_PLIST:-}}
: "${export_options:?Provide the export options plist as the first argument or EXPORT_OPTIONS_PLIST}"
if [[ $export_options != /* ]]; then
  export_options="${MISE_ORIGINAL_CWD:-$PWD}/$export_options"
fi
if [[ ! -f $export_options || ! -r $export_options ]]; then
  echo "Cannot read export options at $export_options" >&2
  exit 1
fi
mkdir -p "$RUNNER_TEMP"
archive="$RUNNER_TEMP/Maimoni.xcarchive"
xcodebuild -project Maimoni.xcodeproj -scheme Maimoni -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" \
  -onlyUsePackageVersionsFromResolvedFile \
  MARKETING_VERSION="${VERSION:-1.0}" CURRENT_PROJECT_VERSION="${CODE:-1}" archive
xcodebuild -exportArchive -archivePath "$archive" \
  -exportOptionsPlist "$export_options" -exportPath "$RUNNER_TEMP/ipa"
