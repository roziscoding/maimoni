#!/usr/bin/env bash
#MISE description="Run the Swift core tests on macOS"
#MISE dir="{{config_root}}/apps/ios"
set -euo pipefail
swift test "$@"
