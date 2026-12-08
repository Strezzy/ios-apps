#!/usr/bin/env python3
"""Render the four requested appearances with Apple's native Icon Composer tool."""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import struct
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'Build'
DOCUMENT = ROOT / 'Resources/Pixli.icon'
RENDITIONS = ['Default', 'Dark', 'ClearLight', 'ClearDark']


def digest(path):
    value = hashlib.sha256()
    with path.open('rb') as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b''):
            value.update(chunk)
    return value.hexdigest()


def main():
    BUILD.mkdir(exist_ok=True)
    for rendition in RENDITIONS:
        (BUILD / f'Pixli-Icon-{rendition}.png').unlink(missing_ok=True)
    developer = os.environ.get('DEVELOPER_DIR')
    if not developer:
        developer = subprocess.check_output(['xcode-select', '-p'], text=True).strip()
    tool = Path(developer).parent / 'Applications/Icon Composer.app/Contents/Executables/ictool'
    source = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
    inputs = {str(file.relative_to(DOCUMENT)): digest(file)
              for file in sorted(DOCUMENT.rglob('*')) if file.is_file()}
    report = {
        'sourceCommit': source,
        'status': 'unavailable',
        'document': 'Resources/Pixli.icon',
        'inputFilesSHA256': inputs,
        'toolPath': str(tool),
        'toolSHA256': None,
        'platform': 'iOS',
        'requestedRenditions': RENDITIONS,
        'renders': {},
        'scope': 'Native Icon Composer renders of the source icon document for iOS. This does not replace physical-device Home Screen appearance testing.',
        'physicalDeviceValidation': 'Not performed.'
    }

    def save():
        (BUILD / 'ICON-RENDER-STATUS.json').write_text(json.dumps(report, indent=2) + '\n')

    if not tool.is_file() or not os.access(tool, os.X_OK):
        report['reason'] = 'The optional Icon Composer renderer is not installed in the selected Xcode. The native icon still compiled as part of the app build.'
        save()
        print(report['reason'])
        return

    report['toolSHA256'] = digest(tool)
    report['status'] = 'failed'
    try:
        with (BUILD / 'icon-render.log').open('w') as log:
            for rendition in RENDITIONS:
                output = BUILD / f'Pixli-Icon-{rendition}.png'
                command = [str(tool), str(DOCUMENT), '--export-image', '--output-file', str(output),
                           '--platform', 'iOS', '--rendition', rendition,
                           '--width', '1024', '--height', '1024', '--scale', '1']
                result = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, timeout=90, check=False)
                if result.returncode:
                    raise RuntimeError(f'Icon Composer failed to render {rendition} (exit {result.returncode}).')
                header = output.read_bytes()[:24]
                if len(header) != 24 or header[:8] != b'\x89PNG\r\n\x1a\n':
                    raise RuntimeError(f'Icon Composer did not produce a PNG for {rendition}.')
                dimensions = struct.unpack('>II', header[16:24])
                if dimensions != (1024, 1024):
                    raise RuntimeError(f'Unexpected {rendition} dimensions: {dimensions}.')
                report['renders'][rendition] = {
                    'file': output.name,
                    'sha256': digest(output),
                    'bytes': output.stat().st_size,
                    'width': dimensions[0],
                    'height': dimensions[1],
                    'command': command,
                    'exitCode': result.returncode
                }
    except (OSError, subprocess.TimeoutExpired, RuntimeError) as error:
        report['reason'] = str(error)
        save()
        print((BUILD / 'icon-render.log').read_text(errors='replace')[-10000:])
        print(str(error), file=sys.stderr)
        raise SystemExit(1)

    report['status'] = 'passed'
    save()
    print('Apple Icon Composer rendered Default, Dark, ClearLight and ClearDark successfully.')


if __name__ == '__main__':
    main()
