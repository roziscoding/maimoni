#!/usr/bin/env bash
#MISE description="Run native Android JVM tests without a device"
#MISE dir="{{config_root}}/apps/android"
#MISE depends=["android:setup"]
set -euo pipefail
./gradlew :app:testDebugUnitTest
