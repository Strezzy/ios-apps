#!/usr/bin/env python3
"""Validate build inputs without requiring an Apple toolchain."""
import json
import plistlib
import struct
from pathlib import Path

root = Path(__file__).resolve().parents[1]
for folder in ("App", "Core", "Views", "Rendering", "Tests/Unit", "Tests/UI"):
    if not (root / folder).is_dir():
        raise SystemExit(f"Missing source directory: {folder}")
if not list((root / "Rendering").rglob("*.metal")):
    raise SystemExit("The Metal transition source is missing.")
icon = root / "Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
payload = icon.read_bytes()
if payload[:8] != b"\x89PNG\r\n\x1a\n" or struct.unpack(">II", payload[16:24]) != (1024, 1024):
    raise SystemExit("App icon must be a 1024x1024 PNG.")
if payload[25] not in (0, 2):
    raise SystemExit("App icon must be opaque (no alpha channel).")
for path in (root / "Resources").rglob("*.json"):
    json.loads(path.read_text())
privacy = plistlib.loads((root / "Resources/PrivacyInfo.xcprivacy").read_bytes())
assert privacy["NSPrivacyTracking"] is False
assert privacy["NSPrivacyCollectedDataTypes"] == []
assert privacy["NSPrivacyTrackingDomains"] == []
print("Validated native source directories, shader, opaque icon, assets and privacy manifest.")
