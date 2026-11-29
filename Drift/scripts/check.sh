#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Build/Screenshots
if [ ! -s Build/simulator-udid.txt ]; then
  python3 scripts/prepare_simulator.py
fi
DRIFT_SIMULATOR=$(cat Build/simulator-udid.txt)
printf 'Running native XCTest on simulator %s\n' "$DRIFT_SIMULATOR"
DRIFT_TEST_EXIT=0
xcodebuild -project Drift.xcodeproj -scheme Drift -configuration Debug \
  -sdk iphonesimulator -destination "platform=iOS Simulator,id=$DRIFT_SIMULATOR" \
  -derivedDataPath Build/Simulator -resultBundlePath Build/Tests.xcresult \
  -parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1 \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 120 \
  -maximum-test-execution-time-allowance 180 \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO test \
  > Build/simulator-tests.log 2>&1 || DRIFT_TEST_EXIT=$?
if [ -d Build/Tests.xcresult ]; then
  printf 'Collecting native test summary and screenshot attachments\n'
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
