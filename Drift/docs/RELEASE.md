# Drift 1.0.0

One image, two glass controls. Explore random direct Imgur image links with a restrained liquid transition, pinch to inspect, swipe to move through the session, and save the currently displayed image to Photos.

## Install

Download **Drift.ipa** and import it through your existing signing or sideloading installer. The app requires **iOS 26.0 or later**. The IPA is an unsigned native arm64 device build; the installer must sign or prepare it. It does not install directly from Safari without a compatible installer.

After publication, refresh the existing **Strezzy’s Apps** source to find Drift beside the other apps. The source URL stays the same.

## Image discovery and saving

The app follows the reference site's five-character random-ID technique, requesting direct Imgur image URLs without a gallery API. The resulting pool is biased toward older identifiers; it is not a uniform or geographic sample. It may include unlisted images accessible by direct URL. Missing images are skipped within a bounded search; server access restrictions and rate limits stop the search and surface a recoverable message.

Saving imports the untouched hosted file into Photos, preserving its available dimensions and encoding. The display preview and shader are never saved. This is the highest resource supplied by the image host, not a promise of the uploader's original file before Imgur's processing. Photos permission is requested only when saving, with add-only access.

There are no app accounts, advertising, analytics, or image uploads. Imgur still receives ordinary image requests. Temporary image files support session history and preloading; clearing the session removes those copies. The app does not maintain a public or searchable collection of discovered links.

## Validation and limits

The release includes the exact source package, a generated Xcode project, SHA-256 checksums, native build inspection, automated test results and native screenshot evidence. Automated browsing and save tests use deterministic fixtures and mocks. Live Imgur availability, physical iPhone performance, Photos permission/import behavior and compatibility with a particular sideload host require testing on the phone. Image availability depends on Imgur; there is no proxy, authentication bypass or rate-limit bypass.

This is the first testable release. Physical-device testing has not been performed by the build environment.
