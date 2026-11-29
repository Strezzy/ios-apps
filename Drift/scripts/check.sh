#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Build/Screenshots
DRIFT_SIMULATOR=$(python3 scripts/select_simulator.py)
printf '%s\n' "$DRIFT_SIMULATOR" > Build/simulator-udid.txt
xcrun simctl boot "$DRIFT_SIMULATOR" > Build/simulator-boot.log 2>&1 || true
xcrun simctl bootstatus "$DRIFT_SIMULATOR" -b >> Build/simulator-boot.log 2>&1
xcrun simctl status_bar "$DRIFT_SIMULATOR" override --time '9:41' \
  --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --batteryState charged --batteryLevel 100 || true
DRIFT_TEST_EXIT=0
xcodebuild -project Drift.xcodeproj -scheme Drift -configuration Debug \
  -sdk iphonesimulator -destination "platform=iOS Simulator,id=$DRIFT_SIMULATOR" \
  -derivedDataPath Build/Simulator -resultBundlePath Build/Tests.xcresult \
  -parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1 \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO test \
  > Build/simulator-tests.log 2>&1 || DRIFT_TEST_EXIT=$?
if [ -d Build/Tests.xcresult ]; then
  xcrun xcresulttool get test-results summary --path Build/Tests.xcresult \
    > Build/TEST-SUMMARY.json
  xcrun xcresulttool export attachments --path Build/Tests.xcresult \
    --output-path Build/Screenshots > Build/attachments.log 2>&1 || true
fi
if [ "$DRIFT_TEST_EXIT" -ne 0 ]; then
  python3 scripts/show_errors.py Build/simulator-tests.log
  exit "$DRIFT_TEST_EXIT"
fi
python3 scripts/collect_checks.py
