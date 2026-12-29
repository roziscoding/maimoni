#!/usr/bin/env bash
#MISE description="Install the signed Android release on a connected device, optionally by serial"
#MISE dir="{{config_root}}/apps/android"
#MISE depends=["android:setup"]
set -euo pipefail
if [[ ! -f key.properties ]]; then
  echo "A signed release requires apps/android/key.properties. Use android:run for debug." >&2
  exit 1
fi
mise run android:release
if [[ -n ${1:-} ]]; then export ANDROID_SERIAL="$1"; fi
adb install -r app/build/outputs/apk/release/app-release.apk
