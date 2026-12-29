#!/usr/bin/env bash
#MISE description="Run semantic-release for the Android app (the Android release workflow runs it on beta and stable)"
#MISE dir="{{config_root}}/apps/android"
#MISE depends=["install"]
set -euo pipefail
node ../../node_modules/semantic-release/bin/semantic-release.js "$@"
