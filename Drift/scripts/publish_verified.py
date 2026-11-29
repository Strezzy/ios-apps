#!/usr/bin/env python3
"""Publish only an exact native package whose source, tests and captures were reviewed."""
import hashlib
import importlib.util
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path
from png_metadata import png_dimensions

ROOT = Path(__file__).resolve().parents[2]
REPO = "Strezzy/ios-apps"
APP = "com.strezzy.drift"
WORK = ROOT / "DriftVerified"


def run(*args, cwd=ROOT, capture=False):
    return subprocess.run(list(args), cwd=cwd, check=True, text=True,
                          stdout=subprocess.PIPE if capture else None).stdout


def api(path):
    return json.loads(run("gh", "api", f"repos/{REPO}/{path}", capture=True))


def load(path):
    return json.loads(Path(path).read_text())


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def validate_approval(approval):
    require(approval.get("schemaVersion") == 1, "Unknown release approval schema")
    require(approval.get("visualReview") == "approved", "Native screenshot review has not been approved")
    require(isinstance(approval.get("workflowRunID"), int) and approval["workflowRunID"] > 0, "Invalid workflow run")
    require(re.fullmatch(r"[0-9a-f]{40}", approval.get("sourceCommit", "")), "Invalid source commit")
    require(re.fullmatch(r"[0-9a-f]{64}", approval.get("ipaSHA256", "")), "Invalid IPA checksum")
    require(re.fullmatch(r"Drift-Build-\d+-\d+", approval.get("artifactName", "")), "Invalid build artifact name")
    require(isinstance(approval.get("reviewedScreenshots"), list) and len(approval["reviewedScreenshots"]) >= 2,
            "Review portrait and landscape native screenshots before publication")


def main():
    require(os.environ.get("GH_REPO", REPO) == REPO, "Publishing destination is not the existing iPhone apps repository")
    approval = load(ROOT / ".github/drift-release/approved.json")
    validate_approval(approval)
    source = approval["sourceCommit"]
    run_id = approval["workflowRunID"]
    workflow = api(f"actions/runs/{run_id}")
    require(workflow["head_sha"] == source, "Build run does not match the approved source")
    require(workflow.get("path", "").split("@")[0] == ".github/workflows/drift.yml", "Unexpected native build workflow")
    require(workflow["status"] == "completed" and workflow["conclusion"] == "success", "Native build and test run must succeed")
    artifacts = api(f"actions/runs/{run_id}/artifacts?per_page=100")["artifacts"]
    artifacts = [a for a in artifacts if a["name"] == approval["artifactName"] and not a["expired"]]
    require(len(artifacts) == 1, "The exact approved build artifact is missing or expired")
    run("git", "fetch", "--no-tags", "--depth=1", "origin", source)
    run("git", "diff", "--exit-code", source, "HEAD", "--", "Drift", ".github/workflows/drift.yml")
    WORK.mkdir(exist_ok=True)
    package_dir = WORK / "Package"
    package_dir.mkdir(exist_ok=True)
    run("gh", "run", "download", str(run_id), "--name", approval["artifactName"], "--dir", str(package_dir))
    build = load(package_dir / "BUILD-REPORT.json")
    checks = load(package_dir / "VALIDATION-REPORT.json")
    require(build["sourceCommit"] == source and checks["sourceCommit"] == source, "Evidence belongs to another source commit")
    require(checks["result"] == "Passed" and checks["failedTests"] == 0 and checks["passedTests"] >= 5,
            "Native XCTest evidence did not pass")
    ipa = package_dir / "Drift.ipa"
    require(digest(ipa) == approval["ipaSHA256"] == build["sha256"], "IPA bytes differ from the approved package")
    require(ipa.stat().st_size == build["bytes"], "IPA size differs from the build inspection")
    spec = importlib.util.spec_from_file_location("drift_package", ROOT / "Drift/scripts/package.py")
    package = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(package)
    info = package.inspect_ipa(ipa)
    require(info["CFBundleShortVersionString"] == build["version"] and info["CFBundleVersion"] == build["build"],
            "Bundle version differs from build evidence")
    known_captures = {item["path"]: item for item in checks["screenshots"]}
    orientations = set()
    for capture in approval["reviewedScreenshots"]:
        relative = capture.get("path", "")
        require(relative in known_captures and ".." not in Path(relative).parts, "Screenshot is not part of native validation")
        expected = known_captures[relative]
        require(digest(package_dir / relative) == capture.get("sha256") == expected["sha256"], "Reviewed screenshot bytes changed")
        dimensions = png_dimensions((package_dir / relative).read_bytes())
        require(all(expected.get(key) == value for key, value in dimensions.items()),
                "Screenshot metadata differs from native validation")
        orientations.add("portrait" if dimensions["height"] > dimensions["width"] else "landscape")
    require(orientations == {"portrait", "landscape"}, "Both native orientations need review")
    for line in (package_dir / "SHA256SUMS.txt").read_text().splitlines():
        expected, filename = line.split(None, 1)
        filename = filename.strip()
        require(Path(filename).name == filename, "Unexpected checksum path")
        require(digest(package_dir / filename) == expected, f"Checksum failed: {filename}")
    require(digest(package_dir / "Drift-Icon.png") == digest(ROOT / "assets/Drift.png"), "Catalog icon differs from the reviewed build")
    require(APP in load(ROOT / "app-registry.json"), "Drift is missing from the existing app registry")
    tag = f"drift-{build['version']}-build{build['build']}"
    require(re.fullmatch(r"drift-\d+(?:\.\d+)*-build\d+(?:\.\d+)*", tag), "Unexpected numeric app version")
    notes = (ROOT / "Drift/docs/RELEASE.md").read_text()
    live_probes = load(package_dir / "LIVE-SOURCES.json")
    require(live_probes == checks.get("liveSourceProbes"), "Live source evidence differs from native validation")
    require(any(probe.get("result") == "success" for probe in live_probes.get("probes", [])),
            "A new source must return an original image through the native parser and decoder")
    live_passed = [probe["host"] for probe in live_probes["probes"] if probe.get("result") == "success"]
    notes += (f"\n## Build evidence\n\nNative arm64 iPhone build and {checks['passedTests']} automated tests passed "
              f"({checks['skippedTests']} skipped). Native portrait and landscape captures were reviewed. "
              "Live source probes used ordinary web requests through the native parsers and image decoder. "
              f"Sources returning a decoded original in this run: {', '.join(live_passed)}. "
              "See LIVE-SOURCES.json for all probe outcomes. Physical iPhone testing and live Imgur discovery "
              "have not been verified by this build.\n\n"
              f"Source commit: `{source}`\n\nIPA SHA-256: `{build['sha256']}`\n\n"
              f"[Native build and checks](https://github.com/{REPO}/actions/runs/{run_id})\n")
    notes_path = WORK / "RELEASE-NOTES.md"
    notes_path.write_text(notes)
    existing = subprocess.run(["gh", "release", "view", tag, "--json", "isDraft,assets"], cwd=ROOT,
                              text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if existing.returncode == 0:
        release = json.loads(existing.stdout)
        names = {a["name"] for a in release["assets"]}
        require("Drift.ipa" in names, "An existing release lacks an IPA; inspect it manually instead of overwriting")
        with tempfile.TemporaryDirectory(prefix="drift-existing-") as directory:
            run("gh", "release", "download", tag, "--pattern", "Drift.ipa", "--dir", directory)
            require(digest(Path(directory) / "Drift.ipa") == build["sha256"], "Never replace published bytes; bump the build number")
        if release["isDraft"]:
            run("gh", "release", "edit", tag, "--draft=false", "--latest=false")
    else:
        assets = [package_dir / name for name in ("Drift.ipa", "Drift-Source.zip", "Drift-XcodeProject.zip",
                  "Drift-Icon.png", "BUILD-REPORT.json", "VALIDATION-REPORT.json", "TEST-SUMMARY.json", "LIVE-SOURCES.json", "SHA256SUMS.txt")]
        for index, capture in enumerate(approval["reviewedScreenshots"], start=1):
            orientation = "Portrait" if known_captures[capture["path"]]["height"] > known_captures[capture["path"]]["width"] else "Landscape"
            output = WORK / f"Drift-{orientation}-{index}.png"
            shutil.copyfile(package_dir / capture["path"], output)
            assets.append(output)
        run("gh", "release", "create", tag, *(str(path) for path in assets), "--target", source,
            "--title", f"Drift {build['version']} ({build['build']})", "--notes-file", str(notes_path), "--draft")
        run("gh", "release", "edit", tag, "--draft=false", "--latest=false")
    release = api(f"releases/tags/{tag}")
    require(not release["draft"] and not release["prerelease"], "The app catalog only accepts a published regular release")
    # Update a fresh, isolated checkout, retaining every unrelated catalog entry exactly.
    with tempfile.TemporaryDirectory(prefix="drift-catalog-") as directory:
        catalog_root = Path(directory)
        run("git", "fetch", "origin", "main")
        run("git", "worktree", "add", "--detach", str(catalog_root), "origin/main")
        try:
            run("git", "config", "user.name", "github-actions[bot]", cwd=catalog_root)
            run("git", "config", "user.email", "41898282+github-actions[bot]@users.noreply.github.com", cwd=catalog_root)
            published = False
            for _ in range(4):
                run("git", "fetch", "origin", "main", cwd=catalog_root)
                run("git", "reset", "--hard", "origin/main", cwd=catalog_root)
                before = load(catalog_root / "apps.json")
                run("python3", "scripts/update_catalog.py", "--tag", tag, cwd=catalog_root)
                after = load(catalog_root / "apps.json")
                drift = next(item for item in after["apps"] if item["bundleIdentifier"] == APP)
                require(drift["versions"][0]["sha256"] == build["sha256"], "Catalog does not select the approved IPA")
                # Existing updater refreshes all metadata; explicitly preserve every unrelated app.
                after["apps"] = [item for item in before["apps"] if item["bundleIdentifier"] != APP] + [drift]
                (catalog_root / "apps.json").write_text(json.dumps(after, indent=2, ensure_ascii=False) + "\n")
                run("python3", "-c", "import json; from scripts.update_catalog import render_readme; render_readme(json.load(open('apps.json')))", cwd=catalog_root)
                run("git", "add", "apps.json", "README.md", cwd=catalog_root)
                changed = subprocess.run(["git", "diff", "--cached", "--quiet"], cwd=catalog_root).returncode
                if not changed:
                    published = True
                    break
                run("git", "commit", "-m", f"List reviewed Drift {build['version']} in the existing iPhone app catalog", cwd=catalog_root)
                pushed = subprocess.run(["git", "push", "origin", "HEAD:main"], cwd=catalog_root).returncode
                if pushed == 0:
                    published = True
                    break
            require(published, "IPA is published, but catalog update needs a retry after concurrent changes")
        finally:
            run("git", "worktree", "remove", "--force", str(catalog_root))
    report = {"release": f"https://github.com/{REPO}/releases/tag/{tag}",
              "downloadURL": f"https://github.com/{REPO}/releases/download/{tag}/Drift.ipa",
              "sourceCommit": source, "ipaSHA256": build["sha256"], "sourceWorkflowRunID": run_id,
              "nativeVisualReview": True, "physicalDeviceTested": False, "liveImgurVerified": False,
              "liveSourceProbes": live_probes, "catalogUpdated": True, "unrelatedCatalogEntriesPreserved": True}
    (WORK / "PUBLICATION-REPORT.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
