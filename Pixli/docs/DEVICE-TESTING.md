# Pixli 0.1.0 device testing

This checklist distinguishes automated checks from what still needs a physical iPhone. Use ordinary test images and messages. Record the exact release tag/build, iPhone model, iOS version, installation method, and the result of each relevant check.

The release's attached build/test reports describe its automated results. Core tests exercise encryption, tampering, recipient/expiry checks, replay handling, receipts, storage, and viewing lifecycle. UI tests exercise the simulator interface and provide native screenshots. Server tests run a local HTTP exchange and verify mailbox behavior. None of those checks proves physical camera quality, radio connectivity, protection of saved screenshots, clear Home Screen rendering, or compatibility with a sideloading host.

## Install and launch

1. Download the release's `Pixli.ipa` from [GitHub Releases](https://github.com/Strezzy/ios-apps/releases).
2. Import and sign/install it using the existing SideStore or LiveContainer setup as applicable. The supplied IPA is unsigned; this is not an App Store install.
3. Launch it and grant camera access when requested. Confirm Camera is the initial page.
4. Deny a permission once, check the explanation and available controls, then grant access in iOS Settings and reopen.
5. Force-quit and reopen. Confirm the existing identity, friends, and saved Pixels persist without reset. A viewing session that was interrupted must not become viewable again.

## Navigation and appearance

- From Camera, swipe the finger **left**: Chats should open. Return to Camera and swipe **right**: Stories should open.
- Check every floating navigation button, the profile/settings button, and Add friend.
- Inspect glass contrast over bright and dark camera scenes; test light and dark system appearances, Larger Text, Reduce Motion, and Reduce Transparency.
- Check that buttons remain reachable above the Home indicator and that media respects its aspect ratio.
- In Home Screen customization, inspect standard light/dark, clear light/dark, and tinted icons. Verify the pixie silhouette, eye detail, background, clipping, and automatic system selection. A compiled `.icon` alone is not visual verification.

## Camera, import, and playback

- Take rear- and front-camera photos. Check focus, orientation, framing, and usable preview quality.
- Tap different focus points and try flash where supported. Flip cameras repeatedly and navigate away/back; the camera should release while not in use.
- Record a short video with audio, stop it manually, then test the automatic stop near 15 seconds. Check orientation, sound, replay, and the 20 MiB limit.
- Deny microphone access and confirm the app handles the restriction without a crash or an unexplained failed recording.
- Background or navigate away during a recording. The unfinished recording should cancel without appearing as a successfully sent Pixel.
- Import a JPEG/HEIC photo and MOV/MP4 video under 20 MiB. Try an oversized file; expect an explicit error. This build does not promise all possible codecs or silent transcoding.
- Verify repeated preview/playback does not leave audio running after dismissal. Check memory use and warmth during several consecutive captures, imports, and deliveries.

## Solo viewing with Just me

1. Capture or import a test photo. In the duration wheel, select **1 second**, send to **Just me**, and open it from Chats. It should close after the media appears for the chosen time, with no download button.
2. Repeat with 5 and 10 seconds. Close one early by swiping down or tapping Close; it must not reopen.
3. Select **∞**. Leave it visible longer than ten seconds, then close it. It must not reopen.
4. During a fresh disappearing Pixel, switch apps, lock the phone, and separately force-quit. Confirm that the Pixel cannot be reopened afterward.
5. Scroll to **Permanent** below ∞. Verify the Permanent reminder appears and accurately explains retention/download. Test OK, Don't show again, and re-enabling **Show Permanent reminder** in Settings.
6. Open the Permanent Pixel, close it, and open it again. Tap the upper-right download button, grant add-only Photos access, and inspect the exported photo/video. Compare dimensions and the actual media bytes where a computer is available; viewing thumbnails alone does not establish original-file preservation.
7. Delete a saved Pixel in Pixli. The Pixli item should disappear; a separately exported Photos copy should remain.

## Two-phone nearby delivery

1. Install the same test release on two iPhones. Keep Wi-Fi and Bluetooth enabled and both phones unlocked.
2. Set different display names. On phone A, scan B's invitation or paste its shared invitation. Compare the code against B's own displayed code, confirm **The codes match**, and add B.
3. Repeat from B to A. One-way invitation import is insufficient.
4. Enable **Nearby sharing** on both phones and grant Local Network access. Connect the known friend if a connection does not form automatically.
5. Send an ordinary photo A→B. Confirm A changes from queued/awaiting delivery to delivered only after B accepts and persists it. Open B's copy using a timed mode and confirm its local disappearance.
6. Test B→A, video, text, ∞, and Keep. Confirm only Keep exposes the media download button.
7. Turn nearby sharing off on B, then send from A. The Pixel should stay queued on A. Turn sharing back on, keep both apps open, and retry; B should receive one copy.
8. Interrupt the connection immediately after B receives a Pixel. Reconnect and retry. An identical retransmission must not create another viewable copy or undo disappearance.
9. Try connecting an unknown nearby phone before exchanging invitations. It must not become a trusted friend automatically.
10. Remove a friend and confirm that person's local Pixels and queued outgoing items are removed. A new identity on another device must require another invitation and code comparison.

## Stories

- Create a Story for Just me, then for one selected verified friend. Check that the selected friend receives it, an unselected friend does not, and new Stories appear before older ones.
- Reopen a Story several times before its 24-hour expiry. It should remain viewable and have no original download control.
- Verify expiry with a controlled test fixture or a full 24-hour trial. Changing the phone clock is not proof of normal expiry behavior and may affect authenticated timestamp checks.
- Delete a local Story and verify the local removal. The first build does not send a remote-revocation command; already delivered copies expire according to their original time.

## Capture and privacy behavior

**This is validation of an experiment, not an expected security guarantee.** Begin with **Experimental photo shield off** and a harmless test image.

| Check | What to inspect |
| --- | --- |
| App switcher / background | Private media should be covered and a disappearing session should end |
| Recording already active | A disappearing Pixel should not be revealed while recording is detected |
| Start recording or screen sharing during viewing | The protected session should close and video/audio should stop |
| Ordinary screenshot, shield off | Inspect the saved screenshot itself; the later “Screenshot detected” notice cannot change it |
| Experimental shield on, photo | Check that the photo is visible normally, then inspect the actual screenshot and recording for real pixels, black output, or the blurred “Nice try.” fallback |
| Experimental shield with Story photo | Check normal viewing and actual captured output separately |
| Video screenshot/recording | Do not assume the photo-rendering experiment protects video |
| Keep Pixel | Confirm intentionally permitted download/reopen behavior |

The experimental fallback downsamples the preview to a tiny color hint, then blurs it and overlays “Nice try.” beneath the protected photo layer. Whether iOS actually captures that fallback, a black layer, or other content remains unverified. Record exactly what iOS captures. Do not label the shield effective based only on its on-screen appearance or a simulator result. Another camera can always photograph displayed content.

## Optional internet mailbox

Only perform this section after deploying the supplied [mailbox service](../Server/README.md) on a host you control. No public endpoint is included.

1. Configure an HTTPS mailbox on both phones using the host's server invitation key. Exchange updated Pixli invitations both ways so the cards contain current drop capabilities.
2. Disable nearby sharing, keep Pixli open, and send a Pixel across different networks. Check foreground receipt and the sender's delivered state.
3. Close the receiving app, send another Pixel, and reopen it. Queued retrieval should occur in the foreground; there is no active APNs wake-up or background-delivery guarantee.
4. On the server, verify the acknowledged payload is deleted and retrying identical bytes does not resurrect it. Check time-based cleanup with test packets.
5. Disconnect the network during upload, fetch, and acknowledgment in separate runs. After reconnecting, check that there is no duplicate viewable Pixel and that unacknowledged outgoing data remains queued.
6. Test an invalid invitation key, revoked read token, full mailbox, expired queued packet, and unavailable host. The app should report or retain the queue rather than claim delivery.
7. Remove the mailbox while its host is available. Confirm that host-side queued packets and access credentials are revoked; share a new invitation after reconnecting.

## Reporting a problem

Include the release tag/build, iPhone/iOS version, installation method, steps, expected result, observed result, and whether nearby sharing or a configured mailbox was used. For capture issues, report the contents of the actual saved screenshot or recording. Use nonsensitive test media and never include private keys, mailbox read/drop tokens, the host registration key, or a friend's invitation in a public issue.
