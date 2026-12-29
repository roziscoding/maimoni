#!/usr/bin/env bash
#MISE description="Build the native Android debug APK without a device"
#MISE dir="{{config_root}}/apps/android"
#MISE depends=["android:setup"]
set -euo pipefail
./gradlew :app:assembleDebug
