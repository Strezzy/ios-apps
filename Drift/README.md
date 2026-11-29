# Drift

A native iPhone image viewer with Liquid Glass controls, brief Metal transitions and original-file saving. Requires iOS 26 or later.

## Use

- Tap refresh or swipe left for another image. Swipe right to revisit recent images.
- Tap the small gear at the top right to choose image sources. Source choices persist, and at least one stays enabled.
- The badge at the top left identifies the image actually on screen, including after a fallback to another host.
- Pinch or double-tap to zoom; drag to pan while zoomed.
- Tap save on the left to add the untouched hosted original to Photos. Permission is requested only when saving, with add-only access.
- Settings also contain motion and haptic controls, image details, a link opener and temporary-file cleanup. Refresh's long-press options remain available.

Images fit the display without cropping. A blurred ambient backdrop fills the remaining space. Brief refraction transitions and a save ripple respect Reduce Motion, Reduce Transparency, Low Power Mode, thermal state and app backgrounding. Browsing stays manual: preloading never automatically advances the image.

## Sources

All source traffic uses ordinary HTTPS webpages, public XML sitemaps and image files. The app does not call image-service APIs, use API keys, log into hosts or route images through an intermediary server. Embedded page metadata can be JSON, but no JSON service endpoint is requested.

| Source | Discovery method | Practical limit |
| --- | --- | --- |
| Imgur | Existing five-character random direct image URLs | Favors the older identifier space; unavailable IDs are skipped. |
| Freeimage.host | Live recent-upload HTML and ordinary pagination | Draws from the public gallery. |
| ImageBin | Public upload index and original image links | The current index is a small changing pool. |
| YourImageShare | Published XML sitemap files, including gzip sitemaps | Draws from the host's indexed image URLs. |
| ImgBB | Two live public profile collections, their HTML pagination, and bounded candidate fallback | A limited collection pool, not every ImgBB upload. |
| Postimages | Four live public gallery collections and viewer-to-original resolution | A limited collection pool; original tokens differ from preview tokens. |
| ImgPuppy | Ordinary random/explore webpages | Several advertised originals were missing during research. |
| Imgbox | Bounded viewer-link candidates and viewer-to-original resolution | No broad discovery verified; service errors observed during research. |
| ImageBam | Bounded viewer-link candidates and viewer-to-original resolution | Access/interstitial failures observed during research; random yield unverified. |

The app initially keeps Imgur enabled and leaves additional sources off. Discovery is not a uniform or geographic sample of all hosted images. Host availability can change independently of the app. There is no built-in content classification or moderation.

## Fallback and resource limits

When multiple sources are selected, at most two different sources are attempted concurrently. A failed candidate advances to another enabled source; rate limits and access/service failures are isolated per host. A valid, decoded image wins and the other work is cancelled. The current image stays visible and saveable throughout the search. If every selected source fails, a small retry notice is shown while the current image remains available.

Only one completed next image is preloaded. Requests are bounded by time and attempt budgets and spaced within each host. The eight-image session history is temporary; changing sources discards stale preloads without changing the current badge or image. The app does not maintain a public or searchable collection of discovered links.

Original downloads retain the existing 50 MB, 100-megapixel and 32,768-pixel edge limits. Display previews are downsampled separately. Long or unusually large animations may use still previews. The saved image is the original downloaded resource, never a rendered screenshot or the shader output.

## Original-file saving

Photos receives the resource through `PHAssetCreationRequest.addResource` without resizing or re-encoding. A save pins its selected file even if the viewer advances. “Original” means the file the host serves at the resolved original-image address; it cannot restore changes the host made during upload. Host-specific extraction avoids known thumbnail and medium-size URLs, especially on ImgBB and Postimages.

There are no app accounts, ads, analytics, tracking SDKs or image uploads. Enabled image hosts receive the normal network requests needed to serve their pages and images.

## Build and verification

See [BUILDING.md](docs/BUILDING.md). GitHub Actions builds an unsigned arm64 iPhone IPA and runs source, state-management and native UI tests. Deterministic UI fixtures and the simulated Photos writer are compiled only for Debug tests. Release uses the actual source adapters and PhotoKit.

Native live-source tests separately exercise ordinary webpage/XML retrieval, original-file downloads and ImageIO decoding on responsive hosts. `LIVE-SOURCES.json` records those observations; it is not a promise that every host is always available. Publication requires a passing native build, tests, live-source evidence and reviewed interface screenshots. The app remains in `Strezzy/ios-apps` and updates the same existing source catalog.

Physical iPhone performance, Photos permissions/imports and behavior inside the chosen signing or sideload host still require device testing.
