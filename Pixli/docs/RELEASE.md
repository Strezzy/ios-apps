# Pixli 0.1.0

First native iPhone development preview, delivered through the existing Strezzy iPhone app release workflow.

## Included

- Camera-first SwiftUI interface with native Liquid Glass controls, blue pixie branding, and light/dark UI support.
- From Camera, swipe left to Chats or right to Stories; all three pages also have direct navigation controls.
- Photo capture, front/rear switching, flash where supported, tap-to-focus, up-to-15-second video recording, and photo/video import.
- A 1–10-second duration wheel, ∞ for one viewing until closed, and Permanent (a compact **Keep** chip) with a reminder and original-file download.
- **Just me** for trying the complete local send/view flow on one phone.
- Friend invitations through QR scanning or pasted links, with an explicit code comparison before adding a friend.
- Signed, encrypted nearby transfers between verified friends while both apps are open; encrypted retry storage and authenticated delivery receipts.
- Text Pixels and selected-friend Stories in newest-first order, with a 24-hour Story expiry.
- Encrypted local media and metadata, per-Pixel keys, one-time viewing state, and deletion of delivered outgoing sources.
- An optional self-hosted HTTPS mailbox server and app configuration screen. No server is deployed by this release.
- A native layered icon package for compilation and system appearance testing.

## Scope of this preview

The media limit is **20 MiB per Pixel**. Camera recordings stop by 15 seconds; imported media must meet the size limit. Permanent export saves the original supplied file; it does not scrub embedded metadata.

Nearby sharing requires invitations exchanged both ways, matching-code confirmation, Local Network permission, Wi-Fi/Bluetooth enabled, and both apps open. A configured internet mailbox is polled in the foreground. There is no public Pixli account service, active APNs setup, background-delivery guarantee, group chat, or multi-device recovery.

The CryptoKit-based messaging protocol is not independently audited and does not implement a ratchet or post-compromise security. Do not interpret automated checks as a security certification.

The **Experimental photo shield** is disabled by default. It tests protected rendering over a heavily downsampled, blurred hint with “Nice try.”; screenshot blocking or replacement in Photos is not guaranteed. The app cannot replace a screenshot after the system has taken it, prevent another camera from photographing the display, or recall an exported copy.

The icon's native package and SwiftUI glass controls require compilation and device inspection. Actual clear/light/dark/tinted Home Screen appearance, physical camera behavior, two-device transfer, screenshots/recording, memory/thermal behavior, and the chosen sideloading host must be verified on an iPhone. See [Device testing](DEVICE-TESTING.md).

The release workflow appends the exact build, automated-check, commit, and checksum results below. It does not mark physical-device checks as passed.
