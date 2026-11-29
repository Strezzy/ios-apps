#!/usr/bin/env python3
"""Create and inspect an unsigned native iPhone IPA; never package a simulator app."""
import hashlib
import json
import os
import plistlib
import shutil
import struct
import subprocess
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "Build"


def inspect_ipa(path):
    with zipfile.ZipFile(path) as archive:
        infos = [p for p in archive.namelist() if p.count("/") == 2 and p.startswith("Payload/") and p.endswith(".app/Info.plist")]
        if len(infos) != 1:
            raise ValueError("IPA must contain exactly one root app")
        app = infos[0].removesuffix("Info.plist")
        info = plistlib.loads(archive.read(infos[0]))
        if info.get("CFBundleIdentifier") != "com.strezzy.drift":
            raise ValueError("Wrong bundle identifier")
        if info.get("DTPlatformName") != "iphoneos" or info.get("CFBundleSupportedPlatforms") != ["iPhoneOS"]:
            raise ValueError("Expected a device build, not simulator output")
        if info.get("MinimumOSVersion") != "26.0":
            raise ValueError("Unexpected deployment target")
        if not info.get("NSPhotoLibraryAddUsageDescription") or info.get("NSPhotoLibraryUsageDescription"):
            raise ValueError("Expected add-only Photos permission")
        binary = archive.read(app + info["CFBundleExecutable"])
        if binary[:4] != b"\xcf\xfa\xed\xfe" or struct.unpack_from("<I", binary, 4)[0] != 0x0100000C:
            raise ValueError("Expected a thin arm64 Mach-O executable")
        offset = 32
        platforms = []
        for _ in range(struct.unpack_from("<I", binary, 16)[0]):
            command, length = struct.unpack_from("<II", binary, offset)
            if length < 8 or offset + length > len(binary):
                raise ValueError("Invalid Mach-O load command")
            if command == 0x32:
                platforms.append(struct.unpack_from("<I", binary, offset + 8)[0])
            offset += length
        if 2 not in platforms or 7 in platforms:
            raise ValueError("Mach-O must target physical iOS, not iOS Simulator")
        for resource in ("Assets.car", "default.metallib", "PrivacyInfo.xcprivacy"):
            if app + resource not in archive.namelist() or len(archive.read(app + resource)) == 0:
                raise ValueError(f"Missing compiled resource: {resource}")
        if archive.read(app + "default.metallib")[:4] != b"MTLB":
            raise ValueError("Invalid compiled Metal library")
        privacy = plistlib.loads(archive.read(app + "PrivacyInfo.xcprivacy"))
        if privacy.get("NSPrivacyTracking") or privacy.get("NSPrivacyCollectedDataTypes"):
            raise ValueError("Unexpected data collection in privacy manifest")
    return info


def main():
    app = BUILD / "Device/Build/Products/Release-iphoneos/Drift.app"
    if not app.is_dir():
        raise SystemExit("Device app has not been built")
    ipa = BUILD / "Drift.ipa"
    with zipfile.ZipFile(ipa, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(app.rglob("*")):
            if path.is_file():
                archive.write(path, "Payload/Drift.app/" + path.relative_to(app).as_posix())
    info = inspect_ipa(ipa)
    source = os.environ.get("GITHUB_SHA") or subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    report = {
        "app": "Drift", "bundleIdentifier": info["CFBundleIdentifier"],
        "version": info["CFBundleShortVersionString"], "build": info["CFBundleVersion"],
        "minimumOS": info["MinimumOSVersion"], "architecture": "arm64",
        "platform": "iPhoneOS", "sourceCommit": source,
        "sha256": hashlib.sha256(ipa.read_bytes()).hexdigest(), "bytes": ipa.stat().st_size,
        "signing": "Unsigned IPA; install using your signing or sideloading tool",
        "physicalDeviceTested": False, "liveImgurVerified": False,
        "compiledMetalLibrary": True, "addOnlyPhotosPermission": True,
    }
    (BUILD / "BUILD-REPORT.json").write_text(json.dumps(report, indent=2) + "\n")
    with zipfile.ZipFile(BUILD / "Drift-XcodeProject.zip", "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted((ROOT / "Drift.xcodeproj").rglob("*")):
            if path.is_file() and "xcuserdata" not in path.parts:
                archive.write(path, path.relative_to(ROOT))
    subprocess.run(["git", "archive", "--format=zip", f"--output={BUILD / 'Drift-Source.zip'}", "HEAD:Drift"], cwd=ROOT.parent, check=True)
    shutil.copyfile(ROOT / "Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png", BUILD / "Drift-Icon.png")
    checksums = []
    for path in sorted(BUILD.iterdir()):
        if path.suffix in (".ipa", ".zip"):
            checksums.append(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}")
    (BUILD / "SHA256SUMS.txt").write_text("\n".join(checksums) + "\n")
    print(f"Packaged and verified Drift {report['version']} ({report['build']}): {report['bytes']} bytes")


if __name__ == "__main__":
    main()
