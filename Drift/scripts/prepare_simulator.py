#!/usr/bin/env python3
"""Boot the selected simulator within a bounded, separately observable CI step."""
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "Build"
BUILD.mkdir(exist_ok=True)
started = time.monotonic()
udid = subprocess.check_output([sys.executable, "scripts/select_simulator.py"],
                               cwd=ROOT, text=True, timeout=30).strip()
(BUILD / "simulator-udid.txt").write_text(udid + "\n")
log_path = BUILD / "simulator-boot.log"
try:
    with log_path.open("w") as log:
        print("Requesting simulator boot…", flush=True)
        # An already booted device returns nonzero here; bootstatus is authoritative.
        subprocess.run(["xcrun", "simctl", "boot", udid], stdout=log, stderr=subprocess.STDOUT, timeout=30)
        log.flush()
        print("Waiting for simulator readiness (maximum 360 seconds)…", flush=True)
        subprocess.run(["xcrun", "simctl", "bootstatus", udid, "-b"],
                       stdout=log, stderr=subprocess.STDOUT, timeout=360, check=True)
        print(f"Simulator ready after {time.monotonic() - started:.1f} seconds.", flush=True)
        subprocess.run(["xcrun", "simctl", "status_bar", udid, "override", "--time", "9:41",
                        "--dataNetwork", "wifi", "--wifiMode", "active", "--wifiBars", "3",
                        "--batteryState", "charged", "--batteryLevel", "100"],
                       stdout=log, stderr=subprocess.STDOUT, timeout=15)
except (subprocess.TimeoutExpired, subprocess.CalledProcessError) as error:
    print(f"Simulator preparation failed: {error}", file=sys.stderr, flush=True)
    print("\n".join(log_path.read_text(errors="replace").splitlines()[-60:]), file=sys.stderr)
    raise SystemExit(1)
