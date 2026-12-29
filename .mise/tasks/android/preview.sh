#!/usr/bin/env bash
#MISE description="Run an isolated Android emulator preview with a sample local budget"
#MISE dir="{{config_root}}"
set -euo pipefail
export MAIMONI_PREVIEW="$(bun .mise/lib/preview.ts)"
test -n "$MAIMONI_PREVIEW"
mise run android:run -- "$@"
