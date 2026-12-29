#!/usr/bin/env bash
#MISE description="Build the Android release APK (signed when key.properties is present)"
#MISE dir="{{config_root}}/apps/android"
#MISE depends=["android:setup"]
set -euo pipefail
./gradlew :app:assembleRelease "$@"
