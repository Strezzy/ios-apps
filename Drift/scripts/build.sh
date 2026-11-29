#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Build
xcodebuild -version > Build/toolchain.txt
xcodebuild -showsdks >> Build/toolchain.txt
python3 scripts/validate_sources.py
xcodegen generate
xcodebuild -project Drift.xcodeproj -scheme Drift -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath Build/Device \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  build > Build/device-build.log 2>&1 || {
    python3 scripts/show_errors.py Build/device-build.log
    exit 1
  }
python3 scripts/package.py
