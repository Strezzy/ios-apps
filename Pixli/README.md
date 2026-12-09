# Pixli

Pixli **0.2.0 (build 2)** is a native iPhone development preview of a camera-centered photo, video, and text messenger. This update adds a full-screen camera with one shutter, an in-place sending flow, grouped Story bubbles, and a persistent **My chat** conversation. SwiftUI's system tab bar supplies the native Liquid Glass interaction. There are no ads, recommendation feed, analytics SDKs, or contact-book uploads.

The messaging protocol has not received an independent security audit. Physical iPhone behavior still needs the checks in [Device testing](docs/DEVICE-TESTING.md). The release's reports identify the automated checks actually completed for that build.

## Download and install

Pixli uses the existing [Strezzy iPhone app repository](https://github.com/Strezzy/ios-apps) and [GitHub Releases](https://github.com/Strezzy/ios-apps/releases). Look for **Pixli 0.2.0 (2)** and download **Pixli.ipa**. Once publication and the catalog update complete, the version also appears in the existing [app source](https://raw.githubusercontent.com/Strezzy/ios-apps/main/apps.json).

Use your existing SideStore or LiveContainer workflow to import, sign, and run the IPA as required by that tool. The release is an **unsigned arm64 iPhone IPA**; downloading the file alone does not install it. No Apple account, certificate, provisioning profile, or signing credential is included. The target requires iOS 26 or later. Installation and host-specific behavior must be checked on your phone.

Release attachments include source, the generated Xcode project, build/test reports, checksums, and native simulator captures when the build gates pass. Read the reports for that exact release. Simulator checks do not establish physical camera, radio, capture-protection, or Home Screen behavior.

## Camera and navigation

The app opens on **Camera**. A literal leftward finger swipe opens **Chats**; a rightward swipe opens **Stories**. The native system tab bar also selects these pages, using iOS's Liquid Glass press/drag interaction and filled selected symbols. Pixli requests cyan selection tint, while iOS manages contrast for the current appearance; the dark Camera bar can render the selected symbol white. The tab bar hides during media viewing, sending, and an open conversation.

The camera preview fills the display behind its floating controls. It uses aspect-fill framing, so the preview may crop the edges of the camera image. The saved photo or video retains its supplied media dimensions. The pixie button opens profile/settings, and the friend button opens invitations and nearby sharing. Set your name in Settings before sharing an invitation.

Use the single shutter in two ways:

- **Tap and release** to take a photo.
- **Press and hold** to record video. Release to finish, or keep holding until the **20-second** cap stops it automatically.

The earlier Photo/Video switch is removed. Camera controls include front/rear switching, flash where available, and tap-to-focus. Preview and capture rotation follow the active camera's rotation coordinator, including after changing cameras or reattaching the preview. Front-camera preview and capture are mirrored. Verify upright framing and saved-media orientation on the actual phone.

The photo-library control imports existing photos and videos. Each Pixel is limited to **20 MiB**; oversized files produce an error rather than silent quality reduction. Imported videos are subject to that size limit, not the camera's recording-duration cap. Importing media does not upload it to a service.

## Sending a Pixel

Capture or import changes the camera into a draft **in the same screen**. The destination, recipient circles, duration wheel, and send button are edited in place. There is no separate capture sheet or recipient sheet.

Choose **Send a Pixel**, select **My chat** or verified friends, then tap **Send Pixel**. When a draft is opened from a conversation's camera button, that conversation is preselected. An unsuccessful partial send keeps track of copies already saved or queued, so retrying does not create duplicate copies for those destinations.

### View time

Open the duration control to select:

| Choice | Recipient behavior |
| --- | --- |
| 1–10 seconds | One viewing, ending when the timer expires or the viewer closes |
| ∞ Until closed | One viewing for as long as the viewer stays open |
| **Permanent**, shown as Keep in the compact chip | Reopen until locally deleted; save the original supplied media with the upper-right download button |

Timed viewing starts when the media is presented. A disappearing Pixel is marked consumed before its plaintext is handed to the viewer, so an interrupted session cannot reopen after a restart. Closing, timing out, or leaving the app ends that viewing. The app removes its local encrypted file and per-item key; that is not a guarantee of physical flash erasure.

Choosing Permanent shows the retention/download reminder. **Don't show again** suppresses later reminders; **Show Permanent reminder** in Settings turns them back on. An exported Photos copy is outside Pixli's deletion rules. Original-quality export preserves the bytes supplied to Pixli; this version does not scrub embedded photo/video metadata.

## Chats and My chat

Chats groups messages into conversations. **My chat** remains available as your own conversation for local text, photos, and videos. It is a real destination backed by the encrypted local store, so you can test the complete viewing flow on one phone.

Open a conversation to type a text Pixel or use its camera button. Unsent text is retained when you leave and return during the same running app session. A sent text Pixel uses ∞ one-session viewing. Self-sent media follows the view-time option selected in its draft; a persistent conversation does not make its disappearing messages permanent.

Saved Permanent media can be reopened and downloaded from its viewer. An opened disappearing Pixel leaves a status entry. Media viewers appear over the current page, and closing returns to that conversation.

### Friends and nearby delivery

1. Install Pixli on both phones. Keep Wi-Fi and Bluetooth enabled.
2. On each phone, open **Friends & invitation** or the add-friend button.
3. Scan the other phone's QR code, or paste its invitation and tap **Review invitation**.
4. Compare the displayed code with the code on that person's phone or through a channel you already trust. Enable **The codes match**, then tap **Add friend**.
5. Repeat in the other direction. Both people must add and verify the other's invitation.
6. Turn on **Nearby sharing**, allow Local Network access, and keep both apps open. Known friends can connect from the nearby list.
7. Send a Pixel. A queued Pixel remains encrypted on the sending phone until a path is available. Its outgoing source is removed after the intended recipient's signed delivery confirmation is verified.

A device's keys identify the friend. A new device requires a new invitation and code check. Nearby discovery does not make an unknown device trusted.

## Stories

Choose **My story** in the media draft, select its audience, and tap **Post story**. **Only me** makes a local story; choosing friends sends it to those selected friends and keeps the sender's local copy.

The Stories page shows **one circular Liquid Glass bubble per author**. Bubbles are ordered by each author's latest post. Opening a bubble plays that author's available posts **oldest first**, with segmented progress and a current/total count.

- Photos play for **five seconds** with the current story metadata. The timing rules also honor a 1–10-second duration if a compatible future story supplies it.
- Videos play once for their actual duration, capped at **20 seconds** in the story viewer.
- Tap the right side to advance; tap the left side to go back. Going back at the first post restarts it.
- The viewer closes after the final post. Swipe down or tap Close to leave earlier.
- A viewing sequence snapshots the posts available when it opens. Posts arriving during playback appear the next time the bubble is opened.

Stories can be replayed until their **24-hour absolute expiry**. Expiry is enforced while browsing and while a viewer is open, including when media fails to load. The viewer's trash button deletes the selected post from this device after confirmation. Playback pauses during confirmation; cancelling restarts that post, and deleting advances to the next available post. Absolute expiry still applies while confirmation is open. The story viewer has no original-file download control. Deleting a local copy does not recall copies already delivered to friends; those follow their original expiry in the standard app.

## Internet mailbox

There is **no deployed public Pixli server or active push-notification service** in this build. Nearby delivery is the first ready-to-test path.

The included [optional mailbox server](Server/README.md) can be deployed on your own HTTPS host. Settings → **Internet mailbox** accepts its address and server invitation key. Mailbox read access stays in device-only Keychain storage; the invitation exposes only the drop capability friends need to deposit encrypted packets. Exchange updated invitations after configuring or replacing a mailbox.

The server holds queued encrypted packets for at most 24 hours and removes them after acknowledgment. A phone's encrypted outgoing retry copy can remain for up to seven days awaiting delivery. Pixli checks a configured mailbox **while the app is open**. APNs credentials, background delivery, a production account/directory service, and hosted infrastructure are not included. Both users should configure a mailbox for two-way internet delivery and receipts.

## Privacy behavior and limits

Content is encrypted locally and separately encrypted for its recipient before transport using Apple's CryptoKit primitives. Contacts are pinned to the keys in the verified invitation. The core verifies signatures, recipients, authenticated expiry, size limits, and replay state. [Protocol and storage details](docs/CRYPTOGRAPHY.md) describe the construction and its limits. Version 0.2.0 does not change the stored-message or encrypted-wire format.

This is a custom prototype protocol. It does not implement a ratchet, post-compromise security, multi-device synchronization, or identity recovery. A mailbox host can observe network addresses, timing, sizes, and public protocol metadata without possessing the media-decryption keys.

The app covers inactive presentation and closes disappearing and Story viewers during detected recording or screen sharing. **Experimental photo shield**, off by default, tests a public protected-rendering path with a heavily downsampled, blurred color hint and “Nice try.” fallback. It is not a promise that screenshots are blocked, blurred, or replaced in Photos. Ordinary screenshot notification occurs after capture; the app cannot rewrite an already-saved screenshot. Video capture blocking and protection against another camera are not provided. Test actual iPhone behavior before relying on it.

The native layered `Pixli.icon` package remains the icon source for Xcode compilation, with system-controlled light, dark, clear, and tinted appearance. Compilation and actual Home Screen results are separate checks. Verify the icon with your phone's appearance controls; see [Icon package notes](docs/IconComposer-Reference.md).

## Build from source

The GitHub workflow builds on the repository's macOS/Xcode runner, creates the native arm64 IPA, runs core/interface checks and mailbox tests, and publishes after its gates succeed. Source can be edited from Linux; iOS compilation uses that macOS workflow.

On a Mac with the workflow's Xcode version and XcodeGen:

```bash
cd Pixli
bash scripts/build.sh
bash scripts/validate.sh
```

The app has no third-party runtime Swift dependencies. To run only mailbox tests from the repository root:

```bash
python3 -m unittest discover -s Pixli/Server -p 'test_*.py' -v
```

Review [Release notes](docs/RELEASE.md), [Device testing](docs/DEVICE-TESTING.md), and [Mailbox setup](Server/README.md) before wider testing.
