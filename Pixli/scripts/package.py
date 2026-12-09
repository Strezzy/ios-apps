#!/usr/bin/env python3
"""Package and verify a real arm64 release; no prior-run test evidence is reused."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'Build'
APP = BUILD / 'Device/Build/Products/Release-iphoneos/Pixli.app'
SCREENSHOTS = ['Pixli-Camera', 'Pixli-Chats', 'Pixli-Stories', 'Pixli-Viewer',
               'Pixli-MyChat', 'Pixli-Composer', 'Pixli-StoryViewer', 'Pixli-NativeTabs',
               'Pixli-Inbox-Pills', 'Pixli-Pinned-Chats']
ICON_RENDITIONS = ['Default', 'Dark', 'ClearLight', 'ClearDark']


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def digest(path):
    value = hashlib.sha256()
    with path.open('rb') as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b''):
            value.update(chunk)
    return value.hexdigest()


def source_commit():
    return subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()


def save(name, report):
    (BUILD / name).write_text(json.dumps(report, indent=2) + '\n')


def package_ipa():
    require(APP.is_dir(), 'A successful native device build is required.')
    info = plistlib.loads((APP / 'Info.plist').read_bytes())
    require(info['CFBundleIdentifier'] == 'com.billy.pixli', 'Unexpected bundle identifier.')
    require(info['CFBundleDisplayName'] == 'Pixli', 'Unexpected app name.')
    require('iPhoneOS' in info['CFBundleSupportedPlatforms'], 'Simulator builds cannot be distributed as an IPA.')
    require((APP / 'PrivacyInfo.xcprivacy').is_file(), 'Privacy manifest is missing.')
    require((APP / 'Assets.car').is_file(), 'Compiled icon/artwork resources are missing.')
    for permission in ['NSCameraUsageDescription', 'NSMicrophoneUsageDescription', 'NSPhotoLibraryAddUsageDescription', 'NSLocalNetworkUsageDescription']:
        require(bool(info.get(permission)), f'Missing permission purpose: {permission}')
    require('_pixli-share._tcp' in info.get('NSBonjourServices', []), 'Nearby discovery declaration is missing.')
    architecture = subprocess.check_output(['lipo', '-archs', str(APP / info['CFBundleExecutable'])], text=True).strip()
    require(architecture == 'arm64', f'Expected native arm64, received {architecture}.')
    ipa = BUILD / 'Pixli.ipa'
    with zipfile.ZipFile(ipa, 'w', zipfile.ZIP_DEFLATED) as archive:
        for item in sorted(APP.rglob('*')):
            if item.is_file():
                archive.write(item, Path('Payload/Pixli.app') / item.relative_to(APP))
    report = {
        'product': 'Pixli',
        'version': info['CFBundleShortVersionString'],
        'build': info['CFBundleVersion'],
        'bundleIdentifier': info['CFBundleIdentifier'],
        'deploymentTarget': info['MinimumOSVersion'],
        'sdk': info.get('DTSDKName'),
        'xcode': info.get('DTXcode'),
        'configuration': 'Release',
        'architecture': architecture,
        'distributionSigned': False,
        'sourceCommit': source_commit(),
        'ipaBytes': ipa.stat().st_size,
        'sha256': digest(ipa),
        'implementation': 'Native SwiftUI and Liquid Glass, AVFoundation capture, CryptoKit encryption, nearby transfer and optional encrypted mailbox.',
        'physicalDeviceValidation': 'Not performed. Camera, microphone, nearby radio delivery, physical-device screen capture behavior, icon appearances and sideloading require iPhone testing.',
        'securityAssessment': 'Automated functional tests are included. This version has not received an independent security audit; screenshot prevention and forensic erasure are not guaranteed.'
    }
    save('BUILD-REPORT.json', report)
    (BUILD / 'SHA256SUMS.txt').write_text(report['sha256'] + '  Pixli.ipa\n')
    print(json.dumps(report, indent=2))


def verify_icon_renders():
    report = json.loads((BUILD / 'ICON-RENDER-STATUS.json').read_text())
    require(report['sourceCommit'] == source_commit(), 'Icon render evidence belongs to a different source commit.')
    require(report['status'] in ['passed', 'unavailable'], 'Native icon rendering failed.')
    document = ROOT / 'Resources/Pixli.icon'
    actual = {str(file.relative_to(document)): digest(file) for file in sorted(document.rglob('*')) if file.is_file()}
    require(report['inputFilesSHA256'] == actual, 'Icon artwork changed after rendering.')
    for rendition in ICON_RENDITIONS:
        output = BUILD / f'Pixli-Icon-{rendition}.png'
        if report['status'] == 'passed':
            record = report['renders'].get(rendition)
            require(record is not None and output.is_file(), f'Missing native icon rendition: {rendition}')
            require(record['exitCode'] == 0 and (record['width'], record['height']) == (1024, 1024), 'Unexpected renderer output.')
            require(output.stat().st_size == record['bytes'] and digest(output) == record['sha256'], f'Icon render changed: {rendition}')
        else:
            require(not output.exists(), 'Stale icon render exists despite unavailable renderer.')
    return report


def verify_validation():
    build = json.loads((BUILD / 'BUILD-REPORT.json').read_text())
    tests = json.loads((BUILD / 'TEST-RESULTS.json').read_text())
    server = json.loads((BUILD / 'SERVER-TEST-RESULTS.json').read_text())
    require(build['sourceCommit'] == source_commit(), 'Build belongs to a different source commit.')
    if os.environ.get('GITHUB_SHA'):
        require(build['sourceCommit'] == os.environ['GITHUB_SHA'], 'Build does not match the current Actions commit.')
    require(build['architecture'] == 'arm64' and build['configuration'] == 'Release', 'Unexpected build configuration.')
    require(build['bundleIdentifier'] == 'com.billy.pixli' and build['sdk'].startswith('iphoneos'), 'Unexpected product or platform.')
    require((BUILD / 'Pixli.ipa').stat().st_size == build['ipaBytes'], 'IPA size changed.')
    require(digest(BUILD / 'Pixli.ipa') == build['sha256'], 'IPA hash changed.')
    require('** BUILD SUCCEEDED **' in (BUILD / 'device-build.log').read_text(), 'Native release build did not succeed.')
    test_log = (BUILD / 'test.log').read_text(errors='replace')
    require('** TEST SUCCEEDED **' in test_log, 'Fresh XCTest run did not succeed.')
    require(tests.get('failedTests') == 0 and tests.get('passedTests', 0) >= 66
            and tests.get('skippedTests', 0) == 0, 'XCTest summary has failures, skipped tests or too few executed tests.')
    for suite in ['CameraRecordingRequestTests', 'ChatThreadsTests', 'MediaPipelineTests',
                  'PixelCryptoTests', 'PixelStoreTests', 'RelayValidationTests',
                  'ShutterPressTests', 'StorySequenceTests', 'ProfileTests', 'InboxPreviewTests', 'PixliUITests']:
        require(suite in test_log, f'Expected test suite was not executed: {suite}')
    require(server['sourceCommit'] == build['sourceCommit'], 'Mailbox evidence belongs to a different commit.')
    require(server['successful'] and server['testsRun'] >= 13 and not server['failures']
            and not server['errors'] and not server.get('skipped', 0), 'Mailbox tests did not succeed.')
    verify_icon_renders()
    for name in SCREENSHOTS:
        file = BUILD / (name + '.png')
        require(file.is_file() and file.stat().st_size > 10000, f'Missing native screenshot: {name}')
        require(file.read_bytes()[:8] == b'\x89PNG\r\n\x1a\n', f'Invalid screenshot: {name}')
    return build, tests, server


def record_validation():
    build, tests, server = verify_validation()
    icons = verify_icon_renders()
    report = {
        'sourceCommit': build['sourceCommit'],
        'version': build['version'],
        'build': build['build'],
        'ipaSHA256': build['sha256'],
        'nativeReleaseBuild': 'passed',
        'testEvidence': 'All checks ran afresh for this source commit; no prior-run evidence was reused.',
        'passedTests': tests['passedTests'],
        'failedTests': tests['failedTests'],
        'skippedTests': tests.get('skippedTests', 0),
        'mailboxTestsRun': server['testsRun'],
        'mailboxTestFailures': server['failures'],
        'mailboxTestErrors': server['errors'],
        'nativeScreenshots': [name + '.png' for name in SCREENSHOTS],
        'nativeIconRenders': icons['status'],
        'nativeIconRenditions': list(icons['renders']),
        'nativeIconRenderScope': icons['scope'],
        'simulatorScope': 'Cryptographic and storage behavior, app navigation, media viewing and the UI interactions exercised by Tests/UI. Fixtures are isolated from the release app.',
        'physicalDeviceValidation': build['physicalDeviceValidation'],
        'securityAssessment': build['securityAssessment']
    }
    save('VALIDATION-REPORT.json', report)
    print(json.dumps(report, indent=2))


def package_deliverables():
    verify_validation()
    source = BUILD / 'Pixli-Source.zip'
    subprocess.run(['git', 'archive', '--format=zip', '-o', str(source), 'HEAD:Pixli'], cwd=ROOT.parent, check=True)
    with zipfile.ZipFile(source) as archive:
        names = archive.namelist()
        require('project.yml' in names and any(n.startswith('App/') and n.endswith('.swift') for n in names), 'Source archive is incomplete.')
        require(any(n.endswith('Pixli.icon/icon.json') for n in names), 'Native icon source is missing.')
        with zipfile.ZipFile(BUILD / 'Pixli-XcodeProject.zip', 'w', zipfile.ZIP_DEFLATED) as project:
            for name in names:
                project.writestr('Pixli/' + name, archive.read(name))
            for file in sorted((ROOT / 'Pixli.xcodeproj').rglob('*')):
                if file.is_file() and 'xcuserdata' not in file.parts:
                    project.write(file, Path('Pixli') / file.relative_to(ROOT))
            project.write(ROOT / 'Resources/Info.plist', 'Pixli/Resources/Info.plist')
    icon = ROOT.parent / 'assets/pixli.png'
    require(icon.is_file(), 'The selected pixie preview is missing from assets/pixli.png.')
    shutil.copyfile(icon, BUILD / 'Pixli-Icon.png')
    deliverables = ['Pixli.ipa', 'Pixli-Source.zip', 'Pixli-XcodeProject.zip', 'Pixli-Icon.png',
                    'BUILD-REPORT.json', 'VALIDATION-REPORT.json', 'TEST-RESULTS.json', 'SERVER-TEST-RESULTS.json',
                    'ICON-RENDER-STATUS.json',
                    *[name + '.png' for name in SCREENSHOTS]]
    deliverables.extend(f'Pixli-Icon-{rendition}.png' for rendition in ICON_RENDITIONS
                        if (BUILD / f'Pixli-Icon-{rendition}.png').is_file())
    (BUILD / 'SHA256SUMS.txt').write_text(''.join(digest(BUILD / name) + '  ' + name + '\n' for name in deliverables))
    print('Packaged IPA, complete source, ready-to-open Xcode project, native screenshots and checksums.')


def main():
    parser = argparse.ArgumentParser()
    action = parser.add_mutually_exclusive_group()
    action.add_argument('--record-validation', action='store_true')
    action.add_argument('--deliverables', action='store_true')
    action.add_argument('--verify', action='store_true')
    args = parser.parse_args()
    BUILD.mkdir(exist_ok=True)
    if args.record_validation:
        record_validation()
    elif args.deliverables:
        package_deliverables()
    elif args.verify:
        verify_validation()
        saved = json.loads((BUILD / 'VALIDATION-REPORT.json').read_text())
        require(saved['sourceCommit'] == source_commit() and saved['ipaSHA256'] == digest(BUILD / 'Pixli.ipa'), 'Validation report does not match the release.')
        for line in (BUILD / 'SHA256SUMS.txt').read_text().splitlines():
            expected, name = line.split('  ', 1)
            require(Path(name).name == name, 'Checksum contains an unsafe path.')
            require(digest(BUILD / name) == expected, f'Release asset changed: {name}')
        print('Release assets and fresh test evidence verified.')
    else:
        package_ipa()


if __name__ == '__main__':
    main()
