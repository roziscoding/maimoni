#!/usr/bin/env bash
#MISE description="Determine or publish the native iOS release"
#MISE dir="{{config_root}}/apps/ios"
#MISE depends=["install"]
set -euo pipefail
node ../../node_modules/semantic-release/bin/semantic-release.js "$@"
