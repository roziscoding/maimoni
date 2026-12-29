#!/usr/bin/env bash
#MISE description="Install the Android emulator and system image, and create the maimoni AVD"
#MISE depends=["android:setup"]
set -euo pipefail

arch=x86_64
if [[ $(uname -m) == arm64 ]]; then arch=arm64-v8a; fi
image="system-images;android-36;google_apis;$arch"
avd=${ANDROID_AVD:-maimoni}

missing=()
for package in emulator "$image"; do
  [[ -d $ANDROID_HOME/${package//;//} ]] || missing+=("$package")
done
if ((${#missing[@]})); then
  yes | sdkmanager --licenses >/dev/null || true
  sdkmanager --install "${missing[@]}"
fi

if ! avdmanager list avd -c | grep -Fxq -- "$avd"; then
  echo no | avdmanager create avd --name "$avd" --package "$image" --device pixel_7
fi
