#!/usr/bin/env bash
#MISE description="Regenerate Android launcher icons from the xxxhdpi foreground (macOS)"
#MISE dir="{{config_root}}/apps/android/app/src/main/res"
set -euo pipefail

source_icon=drawable-xxxhdpi/ic_launcher_foreground.png
for spec in mdpi:108 hdpi:162 xhdpi:216 xxhdpi:324 xxxhdpi:432; do
  target="drawable-${spec%:*}/ic_launcher_foreground.png"
  size=${spec#*:}
  if [[ $target != "$source_icon" ]]; then
    sips -z "$size" "$size" "$source_icon" --out "$target"
  fi
  cp "$target" "drawable-${spec%:*}/ic_launcher_monochrome.png"
done
