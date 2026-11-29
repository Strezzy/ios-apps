# Build and verify Drift

Drift is a native SwiftUI iPhone/iPad app with SwiftUI Metal shaders. Its only project-generation tool is XcodeGen. There are no third-party runtime packages.

The shared GitHub repository runs the native build on macOS with Xcode 26.2. Source editing works on Linux; Apple device compilation and simulator tests require Apple's Xcode toolchain. No signing certificate or Apple account secret is needed to produce the unsigned IPA.

On macOS with Xcode 26.2, an iOS 26+ simulator runtime, Python 3 and XcodeGen:

```sh
cd Drift
bash scripts/build.sh
bash scripts/check.sh
```

`Build/Drift.ipa` contains the arm64 iPhone app. `Build/BUILD-REPORT.json` records source commit, bundle identity, OS target, package checksum, shader and privacy checks. `Build/VALIDATION-REPORT.json` records actual XCTest totals and exported native screenshot hashes. `Build/LIVE-SOURCES.json` records real source-adapter network probes, including per-host success or failure. `Build/Tests.xcresult` retains full native test evidence. The source and generated project ZIPs are separately included.

Unit tests use mocked network responses and generated images. UI tests launch with `-drift-ui-testing`; `-drift-ui-offline` starts with a controlled offline failure. Those fixtures are for tests and are not silently substituted when a live request fails. They do not establish that Imgur is reachable from a phone or that a sideload host will allow Photos imports. A separate live network test probes responsive new hosts using the native parser, transport and ImageIO decoder, and attaches a structured report without publishing discovered image URLs. At least one new host must return a decoded original for the release gate to pass. The report captures that runner’s observations; availability on another network can differ.

## Release gate

The **Build and check Drift** workflow only builds, tests and uploads evidence. After the native screenshots are reviewed, an approved manifest at `.github/drift-release/approved.json` identifies an exact successful workflow run, source commit, artifact, IPA hash, and reviewed screenshot hashes. The **Publish reviewed Drift** workflow verifies all of them, including unchanged application sources, before publishing that exact package and updating the existing app catalog.

The publisher never overwrites an existing IPA with different bytes or changes an unrelated app's published version. Future releases need a new `CURRENT_PROJECT_VERSION` in `project.yml`.

## Artwork and privacy manifest

The original icon can be regenerated with `python3 scripts/generate_icon.py`; the generator uses only Python's standard library. It draws the complete icon mathematically and requires no third-party artwork.

The privacy manifest declares app-only preferences (`CA92.1`) and metadata of temporary files within the app container (`C617.1`). It declares no tracking or collected data. See Apple's [required reason API documentation](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons).
