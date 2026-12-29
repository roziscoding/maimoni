#!/usr/bin/env bash
#MISE description="Run an isolated iOS simulator preview with a sample local budget"
#MISE dir="{{config_root}}"
set -euo pipefail
export MAIMONI_PREVIEW="$(bun .mise/lib/preview.ts)"
test -n "$MAIMONI_PREVIEW"
mise run ios:run -- "$@"
