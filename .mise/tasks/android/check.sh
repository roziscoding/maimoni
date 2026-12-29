#!/usr/bin/env bash
#MISE description="Build and test the native Android app"
#MISE depends=["android:build"]
set -euo pipefail
mise run android:test
bun install --frozen-lockfile --filter @maimoni/backend --filter @maimoni/shared
mise run android:integration
