#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/package.py --verify
python3 - <<'PY'
import json
from pathlib import Path

build = json.load(open('Build/BUILD-REPORT.json'))
tests = json.load(open('Build/TEST-RESULTS.json'))
server = json.load(open('Build/SERVER-TEST-RESULTS.json'))
icons = json.load(open('Build/ICON-RENDER-STATUS.json'))
validation = json.load(open('Build/VALIDATION-REPORT.json'))
registry = json.load(open('../app-registry.json'))
if 'com.billy.pixli' not in registry:
    raise SystemExit('Register Pixli before publishing its release.')
release = Path('docs/RELEASE.md')
notes = release.read_text() if release.exists() else '# Pixli\n\nNative iPhone test build.\n'
notes += '\n## Build and checks\n\n'
notes += f"Native arm64 Release build. {tests['passedTests']} XCTest checks passed, {tests.get('skippedTests', 0)} skipped; {server['testsRun']} mailbox checks passed. All automated checks ran afresh for this commit. The {len(validation['nativeScreenshots'])} attached interface images are native simulator screenshots.\n"
if icons['status'] == 'passed':
    notes += '\nApple Icon Composer successfully rendered the Default, Dark, Clear Light and Clear Dark appearances. The attached icon PNGs and ICON-RENDER-STATUS.json record the exact artwork and tool provenance.\n'
else:
    notes += '\nThe native icon compiled in the app. The optional Icon Composer preview renderer was unavailable, so its four appearance renders were not tested. See ICON-RENDER-STATUS.json.\n'
notes += '\nThe IPA needs your sideloading tool to sign it. Physical iPhone camera, nearby radio delivery, screen-capture behavior, Home Screen icon appearance and installation have not been tested here. This version has not received an independent security audit.\n'
notes += f"\nSource commit: {build['sourceCommit']}\n\nIPA SHA-256: `{build['sha256']}`\n"
Path('Build/RELEASE-NOTES.md').write_text(notes)
PY
PIXLI_TAG=$(python3 -c 'import json;r=json.load(open("Build/BUILD-REPORT.json"));print("pixli-"+r["version"]+"-build"+r["build"])')
PIXLI_VERSION=$(python3 -c 'import json;r=json.load(open("Build/BUILD-REPORT.json"));print(r["version"]+" ("+r["build"]+")")')
PIXLI_SOURCE=$(python3 -c 'import json;print(json.load(open("Build/BUILD-REPORT.json"))["sourceCommit"])')
PIXLI_ICON_ASSETS=(Build/ICON-RENDER-STATUS.json)
for PIXLI_RENDITION in Default Dark ClearLight ClearDark; do
  PIXLI_RENDER="Build/Pixli-Icon-${PIXLI_RENDITION}.png"
  if [ -f "$PIXLI_RENDER" ]; then PIXLI_ICON_ASSETS+=("$PIXLI_RENDER"); fi
done
if gh release view "$PIXLI_TAG" >/dev/null 2>&1; then
  # An interrupted catalog update may be retried; a published binary is immutable.
  PIXLI_EXISTING=$(mktemp -d)
  trap 'rm -rf "$PIXLI_EXISTING"' EXIT
  gh release download "$PIXLI_TAG" --pattern Pixli.ipa --dir "$PIXLI_EXISTING"
  cmp Build/Pixli.ipa "$PIXLI_EXISTING/Pixli.ipa"
  rm -rf "$PIXLI_EXISTING"
  trap - EXIT
else
  gh release create "$PIXLI_TAG" \
    Build/Pixli.ipa Build/Pixli-Source.zip Build/Pixli-XcodeProject.zip \
    Build/BUILD-REPORT.json Build/VALIDATION-REPORT.json Build/TEST-RESULTS.json \
    Build/SERVER-TEST-RESULTS.json Build/SHA256SUMS.txt Build/Pixli-Icon.png \
    Build/Pixli-Camera.png Build/Pixli-Chats.png Build/Pixli-Stories.png Build/Pixli-Viewer.png \
    Build/Pixli-MyChat.png Build/Pixli-Composer.png Build/Pixli-StoryViewer.png Build/Pixli-NativeTabs.png \
    Build/Pixli-Inbox-Pills.png Build/Pixli-Pinned-Chats.png \
    "${PIXLI_ICON_ASSETS[@]}" \
    --target "$PIXLI_SOURCE" --title "Pixli $PIXLI_VERSION" \
    --notes-file Build/RELEASE-NOTES.md --draft
fi
gh release edit "$PIXLI_TAG" --draft=false --latest=false

cd ..
# Only catalog outputs enter this isolated worktree; generated Xcode/build files
# cannot accidentally be committed along with the user's existing catalog.
PIXLI_CATALOG_DIR=$(mktemp -d)
git fetch origin main
git worktree add --detach "$PIXLI_CATALOG_DIR" origin/main
trap 'git worktree remove --force "$PIXLI_CATALOG_DIR" >/dev/null 2>&1 || true' EXIT
git -C "$PIXLI_CATALOG_DIR" config user.name 'github-actions[bot]'
git -C "$PIXLI_CATALOG_DIR" config user.email '41898282+github-actions[bot]@users.noreply.github.com'
for PIXLI_ATTEMPT in 1 2 3 4; do
  git -C "$PIXLI_CATALOG_DIR" fetch origin main
  git -C "$PIXLI_CATALOG_DIR" reset --hard origin/main
  (cd "$PIXLI_CATALOG_DIR" && python3 scripts/update_catalog.py --tag "$PIXLI_TAG")
  git -C "$PIXLI_CATALOG_DIR" add apps.json README.md
  if git -C "$PIXLI_CATALOG_DIR" diff --cached --quiet; then
    exit 0
  fi
  git -C "$PIXLI_CATALOG_DIR" commit -m 'Publish Pixli in the iPhone app catalog'
  if git -C "$PIXLI_CATALOG_DIR" push origin HEAD:main; then
    exit 0
  fi
done
echo 'Pixli is released, but its catalog update needs to be retried after concurrent repository changes.' >&2
exit 1
