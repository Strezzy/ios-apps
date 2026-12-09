#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Build
rm -f Build/TEST-RESULTS.json Build/SERVER-TEST-RESULTS.json Build/VALIDATION-REPORT.json
rm -rf Build/Tests.xcresult Build/Screenshots

python3 - <<'PY'
import json
from pathlib import Path
import subprocess
import unittest

suite = unittest.defaultTestLoader.discover('Server', pattern='test_*.py')
with Path('Build/server-tests.log').open('w') as log:
    result = unittest.TextTestRunner(stream=log, verbosity=2).run(suite)
report = {
    'sourceCommit': subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip(),
    'testsRun': result.testsRun,
    'failures': len(result.failures),
    'errors': len(result.errors),
    'skipped': len(result.skipped),
    'successful': result.wasSuccessful(),
}
Path('Build/SERVER-TEST-RESULTS.json').write_text(json.dumps(report, indent=2) + '\n')
print(Path('Build/server-tests.log').read_text())
if not result.wasSuccessful() or result.testsRun == 0:
    raise SystemExit(1)
PY

xcrun simctl list devices available -j > Build/simulators.json
PIXLI_DEVICE=$(python3 - <<'PY'
import json
inventory = json.load(open('Build/simulators.json'))
choices = [(runtime, device) for runtime, devices in inventory['devices'].items()
           if 'iOS-27' in runtime or 'iOS-26' in runtime
           for device in devices if 'iPhone' in device['name'] and device.get('isAvailable', True)]
if not choices:
    raise SystemExit('An iOS 26 or later iPhone simulator is required.')
choices.sort(key=lambda entry: (entry[1].get('state') == 'Booted', 'iOS-27' in entry[0],
                                '17 Pro' in entry[1]['name']), reverse=True)
print(choices[0][1]['udid'])
PY
)
printf '%s' "$PIXLI_DEVICE" > Build/simulator-udid.txt
python3 - "$PIXLI_DEVICE" <<'PY'
import json
from pathlib import Path
import subprocess
import sys

device = sys.argv[1]
inventory = json.load(open('Build/simulators.json'))
selected = next(item for devices in inventory['devices'].values() for item in devices if item['udid'] == device)
path = Path('Build/simulator-boot.log')
print(f"Preparing {selected['name']} ({selected['state']}).", flush=True)
try:
    with path.open('w') as log:
        if selected.get('state') != 'Booted':
            subprocess.run(['xcrun', 'simctl', 'boot', device], stdout=log,
                           stderr=subprocess.STDOUT, timeout=30, check=False)
        subprocess.run(['xcrun', 'simctl', 'bootstatus', device, '-b'], stdout=log,
                       stderr=subprocess.STDOUT, timeout=360, check=True)
except (subprocess.TimeoutExpired, subprocess.CalledProcessError) as error:
    print(f'Simulator startup failed: {error}')
    print(path.read_text(errors='replace')[-10000:])
    raise SystemExit(1)
print('Simulator is ready for fresh unit and interface checks.', flush=True)
PY
xcrun simctl status_bar "$PIXLI_DEVICE" override --time '9:41' --dataNetwork wifi \
  --wifiMode active --wifiBars 3 --batteryState charged --batteryLevel 100

PIXLI_TEST_STATUS=0
xcodebuild -project Pixli.xcodeproj -scheme Pixli -configuration Debug \
  -destination "platform=iOS Simulator,id=$PIXLI_DEVICE" -derivedDataPath Build/Simulator \
  -resultBundlePath Build/Tests.xcresult -parallel-testing-enabled NO \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 90 \
  -maximum-test-execution-time-allowance 180 CODE_SIGNING_ALLOWED=NO test \
  2>&1 | tee Build/test.log || PIXLI_TEST_STATUS=$?

if [ -d Build/Tests.xcresult ]; then
  xcrun xcresulttool get test-results summary --path Build/Tests.xcresult --format json > Build/TEST-RESULTS.json || true
  xcrun xcresulttool export attachments --path Build/Tests.xcresult --output-path Build/Screenshots || true
fi
if [ "$PIXLI_TEST_STATUS" -ne 0 ]; then
  python3 - <<'PY'
from pathlib import Path
lines = Path('Build/test.log').read_text(errors='replace').splitlines()
for i, line in enumerate(lines):
    if 'error:' in line.lower() or 'failed' in line.lower():
        print('\n'.join(lines[max(0, i - 1):i + 3]))
PY
  exit "$PIXLI_TEST_STATUS"
fi

python3 - <<'PY'
import json
from pathlib import Path
import shutil

root = Path('Build/Screenshots')
manifest = json.loads((root / 'manifest.json').read_text())
attachments = [item for test in manifest for item in test['attachments']]
for name in ['Pixli-Camera', 'Pixli-Chats', 'Pixli-Stories', 'Pixli-Viewer',
             'Pixli-MyChat', 'Pixli-Composer', 'Pixli-StoryViewer', 'Pixli-NativeTabs',
             'Pixli-Inbox-Pills', 'Pixli-Pinned-Chats']:
    matches = [item for item in attachments if item['suggestedHumanReadableName'].startswith(name)]
    if not matches:
        raise SystemExit(f'Missing native interface capture: {name}')
    item = max(matches, key=lambda value: str(value.get('timestamp', '')))
    shutil.copyfile(root / item['exportedFileName'], Path('Build') / (name + '.png'))
PY
python3 scripts/package.py --record-validation
