#!/usr/bin/env bash
#MISE description="Build the unsigned native iOS release for iPhone"
#MISE dir="{{config_root}}/apps/ios"
set -euo pipefail
xcodebuild -project Maimoni.xcodeproj -scheme Maimoni -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath DerivedData \
  -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO build "$@"
