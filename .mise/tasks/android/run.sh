#!/usr/bin/env bash
#MISE description="Build and launch the debug app on an Android emulator"
#MISE depends=["android:build"]
#MISE dir="{{config_root}}"
set -euo pipefail

device=${1:-${ANDROID_SERIAL:-}}
if [[ -z $device ]]; then
  device=$(adb devices | awk '$1 ~ /^emulator-/ && $2 == "device" { print $1; exit }')
fi
if [[ -z $device ]]; then
  avd=${ANDROID_AVD:-maimoni}
  if ! avdmanager list avd -c | grep -Fxq -- "$avd"; then
    mise run android:emulator
  fi
  read -r -a extra_args <<<"${ANDROID_EMULATOR_ARGS:-}"
  emulator -avd "$avd" -no-boot-anim ${extra_args[@]+"${extra_args[@]}"} >apps/android/app/build/emulator.log 2>&1 &
  pid=$!
  for ((i=0; i<120; i++)); do
    kill -0 "$pid" || { cat apps/android/app/build/emulator.log >&2; exit 1; }
    device=$(adb devices | awk '$1 ~ /^emulator-/ && $2 == "device" { print $1; exit }')
    [[ -n $device ]] && break
    sleep 1
  done
fi
: "${device:?No emulator connected}"
for ((i=0; i<120; i++)); do
  if [[ $(adb -s "$device" shell getprop sys.boot_completed | tr -d '\r') == 1 ]]; then
    app=ninja.roz.maimoni.poc
    if [[ -n ${MAIMONI_PREVIEW:-} ]]; then app=ninja.roz.maimoni.preview; fi
    adb -s "$device" install -r apps/android/app/build/outputs/apk/debug/app-debug.apk
    exec adb -s "$device" shell am start -S -W -n "$app/app.maimoni.android.MainActivity"
  fi
  sleep 1
done
echo "Android did not finish booting on $device" >&2
exit 1
