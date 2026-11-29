#!/usr/bin/env python3
"""Pick an available iPhone on the newest installed iOS >= 26 runtime."""
import json
import re
import subprocess

data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "--json"]))
candidates = []
for runtime, devices in data["devices"].items():
    match = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not match or int(match[1]) < 26:
        continue
    for device in devices:
        if "iPhone" in device["name"] and device.get("isAvailable", True):
            score = (int(match[1]), int(match[2]), "Pro" in device["name"], device["name"])
            candidates.append((score, device))
if not candidates:
    raise SystemExit("No available iOS 26+ iPhone simulator. Install a runtime in Xcode before running checks.")
chosen = max(candidates, key=lambda item: item[0])[1]
print(chosen["udid"])
