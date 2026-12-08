# Pixli

Pixli 0.1.0 is the first native iPhone test build of a camera-centered photo, video, and text messenger. It uses SwiftUI, native Liquid Glass controls, the blue pixie artwork, and a three-page interface. There are no ads, recommendation feed, analytics SDKs, or contact-book uploads in this build.

This is a development preview. The messaging protocol has not received an independent security audit, and physical iPhone behavior needs the checks in [Device testing](docs/DEVICE-TESTING.md).

## Download and install

Pixli uses the existing [Strezzy iPhone app repository](https://github.com/Strezzy/ios-apps) and [GitHub Releases](https://github.com/Strezzy/ios-apps/releases). Look for the Pixli release and download **Pixli.ipa**. Once publication and the catalog update complete, Pixli is also listed in the existing [app source](https://raw.githubusercontent.com/Strezzy/ios-apps/main/apps.json).

Use your existing SideStore or LiveContainer workflow to import, sign, and run the IPA as required by that tool. The release is an **unsigned arm64 iPhone IPA**, not an App Store installation. Downloading the file alone does not install it. No Apple account, certificate, provisioning profile, or signing credential is included. This target requires iOS 26 or later; installation and host-specific behavior must be checked on your phone.

Release attachments include source, the generated Xcode project, build/test reports, checksums, and native simulator captures when those build gates pass. Read the attached reports for that exact release's results; simulator checks do not establish physical camera, radio, capture-protection, or Home Screen behavior.

## First use

The app opens on **Camera**. From there, a literal leftward swipe opens **Chats**, and a rightward swipe opens **Stories**. The floating navigation control also selects each page.

The pixie button opens profile/settings. The friend button opens invitations and nearby sharing. Set your display name in Settings before sharing your invitation.

Take a photo, switch to Video for a short recording, or use the photo-library button to choose existing media. Camera controls include front/rear switching, flash where available, and tap-to-focus. Captured video is limited to 15 seconds. Each photo or video must be at most **20 MiB**; the app reports oversized files instead of silently reducing their quality. Importing existing media does not require uploading it to a service.

### View time

After capture or import, open the duration wheel. Its choices are:

| Choice | Recipient behavior |
| --- | --- |
| 1–10 seconds | One viewing, ending when the timer expires or the viewer closes |
| ∞ | One viewing for as long as the viewer stays open |
| **Permanent**, shown as Keep in the compact chip | Reopen until locally deleted; save the original supplied file using the upper-right download button |

The timer starts when the viewer presents the media. A disappearing Pixel is marked consumed before its plaintext is handed to the viewer, so an interrupted session cannot reopen it after a restart. Closing, timing out, or leaving the app ends that viewing. The app removes its local encrypted file and per-item key; that is not a guarantee of physical flash erasure.

Choosing Permanent shows the reminder that the recipient can reopen and download the file. **Don't show again** suppresses later reminders; **Show Permanent reminder** in Settings turns them back on. A copy exported to Photos is outside Pixli's deletion rules. Original-quality export preserves the bytes supplied to Pixli; this version does not scrub embedded photo/video metadata.

Use **Just me** in the send sheet to try viewing, expiration, and saved Pixels on one phone. This is an explicit local test destination. It does not simulate delivery to another person.

### Friends and nearby delivery

1. Install Pixli on both phones. Keep Wi-Fi and Bluetooth on.
2. On each phone, open **Friends & invitation** or the add-friend button.
3. Scan the other phone's QR code, or paste its shared invitation and tap **Review invitation**.
4. Compare the displayed code with the code on that person's phone or through a channel you already trust. Enable **The codes match**, then tap **Add friend**.
5. Repeat in the other direction. Both people must add and verify the other's invitation.
6. Turn on **Nearby sharing** on both phones, allow Local Network access, and keep both copies of Pixli open. Known friends can connect from the nearby list.
7. Send a Pixel to the friend. A queued Pixel remains encrypted on the sending phone until a path is available. Its outgoing source is removed after the intended recipient's signed delivery confirmation is verified.

A device's keys, not its display name, identify the friend. A new device requires a new invitation and code check. Nearby discovery does not make an unknown device trusted. Friend conversations also support text Pixels, which use the one-session disappearing behavior in this version.

### Stories

Select **Story** in the media composer, choose its audience, and send. Stories appear newest first, can be reopened within their **24-hour** lifetime, and have no recommendation ranking. The sender keeps a local copy until expiry. Only the selected friends receive the story.

Stories do not offer the original-file download control. Deleting a local story removes that device's copy; this version does not remotely revoke a copy already delivered to another device. Its signed 24-hour expiry remains in force in the standard Pixli app.

## Internet mailbox

There is **no deployed public Pixli server or active push-notification service** in this build. Nearby delivery is the first ready-to-test path.

The included [optional mailbox server](Server/README.md) can be deployed on your own HTTPS host. Settings → **Internet mailbox** accepts its address and server invitation key. Mailbox read access stays in device-only Keychain storage; the invitation exposes only the drop capability needed for friends to deposit encrypted packets. Exchange updated invitations after configuring or replacing a mailbox.

The server holds queued encrypted packets for at most 24 hours and removes them after acknowledgment. A phone's encrypted outgoing retry copy can remain for up to seven days awaiting delivery. In this version, Pixli checks a configured mailbox **while the app is open**. APNs credentials, background delivery, a production account/directory service, and hosted infrastructure are not included. Both users should configure a mailbox for two-way internet delivery and receipts.

## Privacy behavior and limits

Content is encrypted locally and separately encrypted for the recipient before transport, using Apple's CryptoKit primitives. Contacts are pinned to the keys in the verified invitation. The core verifies signatures, recipients, authenticated expiry, size limits, and replay state. [Protocol and storage details](docs/CRYPTOGRAPHY.md) describe the construction and its limits.

This is a custom prototype protocol. It does not implement a ratchet, post-compromise security, multi-device synchronization, or identity recovery. A mailbox host can observe network addresses, timing, sizes, and public protocol metadata even though it has no media-decryption keys.

The app covers inactive presentation and closes disappearing viewers during detected recording or screen sharing. **Experimental photo shield**, off by default, tests a public protected-rendering path for disappearing photos and Stories with a heavily downsampled, blurred color hint and “Nice try.” fallback. It is not a promise that screenshots are blocked, blurred, or replaced in Photos. Ordinary screenshot notification occurs after capture; the app cannot rewrite an already-saved screenshot. Video capture blocking and protection against another camera are not provided. Test the behavior on the actual iPhone before relying on it.

The native layered `Pixli.icon` package supplies the icon source for Xcode compilation. The intention is system-controlled light, dark, clear, and tinted appearance; compilation and actual Home Screen results are separate checks. Verify the icon with your phone's appearance controls. See [Icon package notes](docs/IconComposer-Reference.md).

## Build from source

The GitHub workflow builds on the repository's macOS/Xcode runner, creates the native arm64 IPA, runs core and interface checks plus mailbox tests, and publishes only after its gates succeed. Source can be edited from Linux; iOS compilation uses that macOS workflow.

On a Mac with the workflow's Xcode version and XcodeGen:

```bash
cd Pixli
bash scripts/build.sh
bash scripts/validate.sh
```

The app has no third-party runtime Swift dependencies. To run only the mailbox tests from the repository root:

```bash
python3 -m unittest discover -s Pixli/Server -p 'test_*.py' -v
```

Review [Release notes](docs/RELEASE.md), [Device testing](docs/DEVICE-TESTING.md), and [Mailbox setup](Server/README.md) before wider testing.
