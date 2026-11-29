# Drift

A native iPhone image viewer with two floating Liquid Glass controls: save on the left, next image on the right. Requires iOS 26 or later.

## Use

- Tap refresh or swipe left for another image. Swipe right to revisit recent images.
- Pinch or double-tap to zoom. Drag to pan while zoomed.
- Tap save to import the hosted original into Photos. Permission is requested only when you save, and only to add images.
- Hold refresh for a direct-link opener and options. Motion effects and haptics can be changed independently.

Images fit the display without cropping. A blurred ambient backdrop fills remaining space. Transitions use brief Metal refraction; a successful Photos import triggers a small ripple. Reduced Motion, Reduced Transparency, Low Power Mode, thermal state and app backgrounding are respected. There is no continuous decorative animation.

## Image source

The source matches the five-character direct-link approach observed in [the reference website](https://www.maxitter.com/imgur/): generate an identifier from ASCII letters and digits, request its un-suffixed `i.imgur.com` image URL, and skip missing images. It does not use the gallery API. This is not a geographically representative or uniform sample of all Imgur uploads; five-character identifiers favor older uploads. Hidden-link images can appear.

Requests run sequentially with a 350 ms minimum spacing, 36-candidate/30-second search budget, server-directed cooldown, and at most one preloaded image. The app stops on rate limits or access restrictions. Authentication challenges, private accounts and access restrictions are not bypassed. History is limited to eight images for the current session, and temporary originals are removed as they leave use.

The app has no account, analytics or advertising service. Image requests go directly to Imgur, which receives the normal connection information needed to serve them. There is no built-in content moderation; images can be unexpected or mature.

## Original-file saving

The display preview is downsampled separately. Photos receives the downloaded resource through `PHAssetCreationRequest.addResource` without screenshotting, resizing or re-encoding. A save keeps its selected file alive even if the viewer advances meanwhile. GIF/APNG previews are bounded for memory; the saved resource is unchanged. Long or unusually large animations may show a still preview.

"Original" means the highest-resolution hosted file available at that direct address. It does not restore data that Imgur changed during upload. See [Imgur's file-size and compression documentation](https://help.imgur.com/hc/en-us/articles/26511665959579-What-files-can-I-upload-Is-there-a-size-limit) and [post visibility documentation](https://help.imgur.com/hc/en-us/articles/26480452090779-Post-Privacy-Settings).

## Build and testing

See [BUILDING.md](docs/BUILDING.md). GitHub Actions builds an unsigned arm64 iPhone IPA and runs source, state-management and UI tests on an iPhone simulator. Test fixtures are locally drawn and the simulated save writer is compiled only into Debug builds; Release builds use the real image source and PhotoKit. Native screenshot review precedes release publication.

The app lives in `Strezzy/ios-apps` and uses its existing release catalog. The IPA needs the user's signing/sideloading installer or LiveContainer. Physical iPhone performance, real Photos permissions, live Imgur availability and the chosen sideload host still require device testing.
