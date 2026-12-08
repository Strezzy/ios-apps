#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Build
xcodebuild -version > Build/toolchain.txt
xcodebuild -showsdks >> Build/toolchain.txt
xcodegen generate
xcodebuild -project Pixli.xcodeproj -scheme Pixli -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath Build/Device \
  ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build > Build/device-build.log 2>&1 || {
    python3 - <<'PY'
from pathlib import Path
lines = Path('Build/device-build.log').read_text(errors='replace').splitlines()
for i, line in enumerate(lines):
    if 'error:' in line.lower():
        print('\n'.join(lines[max(0, i - 2):i + 4]))
print('\n'.join(lines[-45:]))
PY
    exit 1
  }
python3 scripts/package.py
python3 scripts/render_icons.py
