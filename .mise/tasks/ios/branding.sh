#!/usr/bin/env bash
#MISE description="Regenerate iOS icon sizes from the 1024px App Store icon"
#MISE dir="{{config_root}}/apps/ios/Resources/Assets.xcassets/AppIcon.appiconset"
set -euo pipefail

source_icon=Icon-App-1024x1024@1x.png
bun -e '
  const { images } = await Bun.file("Contents.json").json()
  for (const { filename, size, scale } of images)
    console.log(filename, parseFloat(size) * parseInt(scale))
' | sort -u | while read -r target pixels; do
  if [[ $target != "$source_icon" ]]; then
    sips -z "$pixels" "$pixels" "$source_icon" --out "$target"
  fi
done
