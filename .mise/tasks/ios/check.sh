#!/usr/bin/env bash
#MISE description="Build and test the native iOS app"
#MISE depends=["ios:build"]
set -euo pipefail
mise run ios:test
