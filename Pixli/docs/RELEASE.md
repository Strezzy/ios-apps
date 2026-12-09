# Pixli 0.2.0 (build 2)

This development-preview update rebuilds the camera and navigation flow, groups Stories by author, and adds a persistent **My chat** conversation. It uses the existing Strezzy iPhone app release workflow and retains Pixli's identity, encrypted storage, and message format.

## Changed

- **Native system navigation:** SwiftUI TabView supplies iOS's Liquid Glass tab bar, including its press/drag interaction and filled selected symbols. Pixli requests cyan selection tint; iOS manages contrast and can use white on the dark Camera bar. From Camera, a leftward swipe opens Chats and a rightward swipe opens Stories.
- **Full-screen camera:** the preview extends behind floating controls. The active camera's rotation coordinator drives preview/capture angles, including camera switches and preview reattachment. Front preview and capture are mirrored.
- **One shutter:** tap for a photo; hold for video; release to finish. Recording stops automatically at **20 seconds**. The Photo/Video switch is removed. Cancelled or released permission requests cannot start a recording later.
- **In-place sending:** capture/import becomes a draft in the same screen. Destination, recipient circles, and the duration wheel are inline. Sending does not require another capture screen or recipient sheet. Partial-send retries retain the destinations already saved or queued.
- **Grouped Stories:** each author has one circular Liquid Glass bubble. Opening it plays that author's posts oldest first, with segmented progress, tap-right advance, tap-left back/restart, and dismissal after the last post.
- **Story autoplay:** current photo posts use five seconds; videos play once for their actual duration, up to 20 seconds. A separate absolute-expiry timer prevents a post remaining visible beyond its 24-hour expiry.
- **Conversation-based Chats:** friends and **My chat** have their own conversation view for text and media. My chat is always available. Unsent text survives navigation away and back during the same running app session. A conversation's camera button preselects its recipient.

## Retained

- The 1–10-second duration wheel, ∞ one-session viewing, and Permanent with its retention/download reminder. Permanent media can be reopened and exported in its original supplied quality.
- Explicit friend-code verification, signed/encrypted nearby transfers, encrypted retry storage, authenticated delivery receipts, and one-time viewing state.
- Encrypted media and metadata, per-Pixel keys, delivered-outgoing-source deletion, the native layered icon package, and the experimental photo shield.
- The optional self-hosted HTTPS mailbox and foreground polling. This release does not deploy a server or activate push notifications.

## Preview scope

The media limit remains **20 MiB per Pixel**. The 20-second recording limit applies to camera capture; imported media must meet the file-size limit. The Story viewer caps video presentation at 20 seconds. Permanent export preserves the supplied file and does not scrub embedded metadata.

Stories can be replayed until their original 24-hour expiry and have no download control. Their local-copy delete action pauses playback for confirmation and advances after deleting the selected post; it does not recall delivered copies. Absolute expiry remains active during confirmation. My chat is a persistent conversation; its disappearing Pixels still follow their chosen viewing rules. Text Pixels use ∞ one-session viewing. Unsent text drafts are not persisted across app restarts.

Nearby sharing requires invitations exchanged both ways, matching-code confirmation, Local Network permission, Wi-Fi/Bluetooth enabled, and both apps open. Configured internet mailboxes are polled in the foreground. There is no public Pixli account service, active APNs setup, background-delivery guarantee, group chat, or multi-device recovery.

The CryptoKit-based protocol is not independently audited and does not implement a ratchet or post-compromise security. Automated checks are not a security certification. Experimental photo protection remains off by default and does not guarantee screenshot blocking or replacement. The app cannot recall exported copies or prevent another camera from photographing the display.

Physical camera orientation/framing, hold-to-record cancellation, native tab-bar interaction, two-device transfer, screenshot behavior, Home Screen icon appearances, memory/thermal behavior, and sideload-host compatibility require iPhone validation. See [Device testing](DEVICE-TESTING.md).

The release workflow appends the exact fresh build, automated-check, commit, and checksum results below. These notes do not predeclare a passing result or mark physical-device checks as completed.
