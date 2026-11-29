# Drift 1.1.0

Choose the websites in your image mix from a small settings menu at the top right. Each displayed image has a compact source badge at the top left, with the host name and a bundled site icon where available. The two original bottom controls, manual browsing, zoom and Metal effects stay familiar.

## New sources and fallback

The existing Imgur source is joined by toggles for ImgBB, Freeimage.host, Postimages, Imgbox, ImageBam, ImgPuppy, ImageBin and YourImageShare. Imgur remains selected by default; additional sources are opt-in and the selection is saved between launches.

All retrieval uses ordinary HTTPS webpages, public XML sitemaps and direct image files. There are no image-service API calls, API keys, accounts, intermediary servers or bundled demonstration images in the release. Sources have different discovery methods; these are not uniform samples of every upload on a host. ImgBB and Postimages use a limited set of live public profile/gallery collections. Imgur keeps its existing five-character random-link technique.

Failed requests, deleted files, invalid image responses, rate limits and unavailable hosts trigger attempts through other enabled sources. The current image and its correct attribution remain visible until a replacement has actually downloaded and decoded. Preloading prepares the next image without automatically advancing the viewer. If every enabled source is unavailable, the app retains the current image and offers a recoverable retry.

Live research verified original-image responses from Freeimage.host, ImageBin, YourImageShare, ImgBB and Postimages. Imgbox returned service errors, ImageBam returned access errors, and several advertised ImgPuppy files were missing. Those connectors can be selected, but their availability is not promised; fallback handles their failures. Imgbox and ImageBam use monogram icons where a site icon could not be retrieved.

## Install the update

Refresh the existing **Strezzy’s Apps** source and update Drift, or download **Drift.ipa** and import it through your existing signing or sideloading installer. The app retains bundle identifier `com.strezzy.drift` and requires **iOS 26.0 or later**. This is an unsigned native arm64 device build.

## Saving and verification

Saving imports the untouched hosted original into Photos without resizing or re-encoding it. Preview sizing and shaders do not change the saved file. Photos permission is requested only when saving, with add-only access.

The release includes the exact source, generated Xcode project, package checksums, XCTest results, reviewed native interface captures and a live-source probe report. UI tests use generated artwork and simulated Photos saves. Separate native network tests exercise real webpage parsing, original-file retrieval and decoding. Physical iPhone performance, actual Photos imports and behavior in a particular sideload host still need device testing; host availability can change independently of the app.
