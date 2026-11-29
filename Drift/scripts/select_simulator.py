#!/usr/bin/env python3
"""Pick an available iPhone on the newest installed iOS >= 26 runtime."""
import json
import re
import subprocess
import sys
from pathlib import Path

data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "--json"]))
candidates = []
for runtime, devices in data["devices"].items():
    match = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not match or int(match[1]) < 26:
        continue
    for device in devices:
        if "iPhone" in device["name"] and device.get("isAvailable", True):
            score = (int(match[1]), int(match[2]), "Pro" in device["name"], device["name"])
            candidates.append((score, runtime, device))
if not candidates:
    raise SystemExit("No available iOS 26+ iPhone simulator. Install a runtime in Xcode before running checks.")
_, runtime, chosen = max(candidates, key=lambda item: item[0])
build = Path(__file__).resolve().parents[1] / "Build"
build.mkdir(exist_ok=True)
(build / "SIMULATOR-SELECTION.json").write_text(json.dumps({
    "runtime": runtime, "name": chosen["name"], "udid": chosen["udid"],
    "initialState": chosen["state"],
}, indent=2) + "\n")
print(f"Selected {chosen['name']} / {runtime} / {chosen['udid']}", file=sys.stderr, flush=True)
print(chosen["udid"])
