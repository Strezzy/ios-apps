#!/usr/bin/env python3
"""Require real passing native tests and native interface captures before review."""
import hashlib
import json
import subprocess
from pathlib import Path
from png_metadata import png_dimensions

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "Build"
summary = json.loads((BUILD / "TEST-SUMMARY.json").read_text())
passed = int(summary.get("passedTests", 0))
failed = int(summary.get("failedTests", 0))
skipped = int(summary.get("skippedTests", 0))
if summary.get("result") != "Passed" or failed or passed < 5:
    raise SystemExit(f"Native tests did not pass: {passed} passed, {failed} failed, result={summary.get('result')}")
screenshots = []
for path in sorted((BUILD / "Screenshots").rglob("*.png")):
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        continue
    dimensions = png_dimensions(data)
    if dimensions["width"] < 600 or dimensions["height"] < 600:
        continue
    screenshots.append({"path": path.relative_to(BUILD).as_posix(), **dimensions,
                        "sha256": hashlib.sha256(data).hexdigest()})
if not any(p["height"] > p["width"] for p in screenshots):
    raise SystemExit("No native portrait screenshot was exported from XCTest attachments")
if not any(p["width"] > p["height"] for p in screenshots):
    raise SystemExit("No native landscape screenshot was exported from XCTest attachments")
live_reports = []
for path in (BUILD / "Screenshots").rglob("*"):
    if not path.is_file() or path.suffix.lower() not in (".json", ".txt") or path.stat().st_size > 200_000:
        continue
    try:
        payload = json.loads(path.read_text())
    except (ValueError, UnicodeError):
        continue
    if isinstance(payload, dict) and payload.get("kind") == "drift-live-source-probes":
        live_reports.append(payload)
if len(live_reports) != 1:
    raise SystemExit("Expected one native live source validation attachment")
live_sources = live_reports[0]
if not any(probe.get("result") == "success" for probe in live_sources.get("probes", [])):
    raise SystemExit("No new image host returned a decoded original in the native live checks")
(BUILD / "LIVE-SOURCES.json").write_text(json.dumps(live_sources, indent=2) + "\n")
report = {
    "result": "Passed", "passedTests": passed, "failedTests": failed, "skippedTests": skipped,
    "sourceCommit": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
    "screenshots": screenshots, "physicalDeviceTested": False, "liveImgurVerified": False,
    "fixtureMode": "Deterministic locally generated artwork; source and save failures tested with mocks",
    "visualReviewRequired": True,
    "liveSourceProbes": live_sources,
}
(BUILD / "VALIDATION-REPORT.json").write_text(json.dumps(report, indent=2) + "\n")
print(f"Native checks: {passed} passed, {skipped} skipped; {len(screenshots)} screenshot attachments ready for review.")
