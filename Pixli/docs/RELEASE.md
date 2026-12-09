# Pixli 0.3.0 (build 3)

This update fixes ordinary photo/Story viewing and rebuilds the inbox around compact Liquid Glass chat pills with unread rings, direct photo opening, message previews, pinning, and profile photos.

## Changed

- **Normal photos again:** retired the broken Experimental photo shield and its blurred “Nice try.” fallback. An older saved setting is ignored. Photos and Stories use the normal image renderer before any capture occurs.
- **Glass chat pills:** conversations use a two-column grid with a circular avatar, gently alternating name/text preview, and a right-side chevron. Narrow screens and accessibility text sizes use one column. Reduce Motion stops the pulse and typing cycle.
- **Unread rings:** incoming photo/video Pixels pulse blue; incoming text pulses yellow. The newest unread event sets the main ring, and mixed threads show both colored status dots. Reading a photo and reading text update their counts separately.
- **Direct photo opening:** an unopened photo appears as a deliberately pixelated hint in the avatar circle. Tapping that circle opens the photo immediately; tapping the pill's name/arrow opens the conversation. After viewing, the circle returns to the person's profile photo or initial.
- **Temporary previews:** photo hints and short text snippets do not start timers, consume content, or create plaintext cache files. They clear when no longer eligible and hide while covered, inactive, or being recorded/shared. Permanent text can remain previewable; Permanent photos stop replacing avatars after their first view.
- **Pinned chats:** touch and hold a friend's pill to Pin chat or Unpin chat. Pinned friends stay above My chat and persist across app restarts and invitation refreshes.
- **Profile photos:** choose/remove a photo in Settings. The image is normalized to a small square JPEG and sent to verified friends with the next encrypted Pixel. Newer authenticated profiles supersede older ones; delayed packets and old invitations cannot roll them back. Public QR invitations do not include the image.

## Existing camera and messaging flow

The native system Liquid Glass tab bar, edge-to-edge camera, tap-for-photo/hold-for-video shutter with a 20-second limit, inline send controls, grouped autoplay Stories, self messaging, 1–10-second/∞/Permanent choices, and original-quality Permanent downloads remain. From Camera, a leftward swipe opens Chats and a rightward swipe opens Stories.

Identity keys, verified friends, encrypted local storage, existing messages, and v1 wire framing remain compatible. Profile/pin/read metadata is optional, and existing size limits stay in place. Version 0.2 did not record reads of Permanent Pixels, so those older records may initially appear unread until opened once in this version; their originals remain available.

## Screenshot behavior

The app still covers inactive presentation and closes disappearing/Story viewers during detected screen recording or sharing. Ordinary iOS screenshot notification arrives after capture. This update does **not** substitute a blurred “Nice try.” image into Photos, and it does not claim reliable individual-screenshot blocking. Another camera can photograph the screen. See Apple's [screenshot notification documentation](https://developer.apple.com/documentation/uikit/uiapplication/userdidtakescreenshotnotification) and the [device checklist](DEVICE-TESTING.md).

## Preview scope

This remains a native iPhone development preview for iOS 26 or later. The IPA is unsigned and needs the existing sideloading setup to sign/install it. The media limit is 20 MiB per Pixel; camera recordings stop at 20 seconds. Stories expire after 24 hours. Profile images are at most 96 pixels per dimension and 2 KiB so they fit inside the existing encrypted metadata limit.

Nearby delivery requires exchanged/verified invitations and both apps open. The optional self-hosted HTTPS mailbox is polled in the foreground. No public Pixli service or active push-notification service is deployed. The custom CryptoKit protocol has not received an independent security audit and does not implement a ratchet or multi-device recovery. Deletion cannot recall exported copies or guarantee physical flash erasure.

Physical camera behavior, two-phone delivery, capture behavior, Home Screen icons, accessibility settings, and sideload-host compatibility still require iPhone validation. The release workflow appends the fresh native build, test, commit, and checksum evidence below; these notes do not predeclare a passing result or mark physical checks complete.
