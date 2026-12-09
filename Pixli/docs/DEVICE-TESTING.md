# Pixli 0.3.0 (build 3) device testing

Use ordinary test images and messages. Record the release tag/build, iPhone model, iOS version, installation method, and each observed result. This checklist describes expected behavior to verify on a physical iPhone; it is not a record of completed checks.

The release's attached reports identify its actual automated results. The test suite covers crypto/storage and viewing rules, grouping/navigation/timing rules, camera request state, media loading, simulator interactions, and mailbox behavior. Simulator results do not prove physical camera orientation, radio connectivity, actual screenshot output, clear Home Screen rendering, or compatibility with a sideloading host.

## Install, update, and launch

1. Download `Pixli.ipa` from the [Pixli release](https://github.com/Strezzy/ios-apps/releases). Import and sign/install it using the existing SideStore or LiveContainer setup as applicable; the IPA is unsigned.
2. When updating an existing installation, confirm the identity code, friends, queued messages, and saved Pixels are retained. The update adds optional profile/pin/read metadata without replacing the identity or changing v1 framing. Older Permanent Pixels may initially appear unread because v0.2 never recorded their read state; opening them once should clear that state without deleting the file.
3. Launch and grant camera access when requested. Camera should be the initial page.
4. Deny camera access once; inspect the explanation and available controls. Grant it in iOS Settings, reopen, and confirm recovery.
5. Force-quit and reopen. Saved state should remain. An interrupted disappearing viewing session must not become viewable again.

## Native navigation and screen coverage

- From Camera, move the finger **left** to open Chats. Return to Camera and move **right** to open Stories.
- Tap every native tab. Press and drag across the tab bar to inspect the system's Liquid Glass touch lens and selection behavior. Check the filled selected icon and the system's selection tint and contrast. Pixli requests cyan; the dark Camera bar can render the selected icon white.
- Check that the camera preview extends behind the floating controls and to all screen edges without an unintended panel, white strip, or exposed background. Compare bright and dark scenes. Aspect-fill preview cropping is expected; check the captured file separately for orientation and dimensions.
- Confirm the tab bar hides while composing, inside a conversation, and while viewing a Pixel or Story, then returns at the appropriate parent page.
- Verify that tapping a Story's left/right area never swipes the underlying page. Repeatedly close and reopen the same author's bubble, including quickly during the dismissal fade; it should begin with a fresh viewer.
- Check profile/settings and Add friend. Test light/dark appearances, Larger Text, Reduce Motion, Reduce Transparency, and controls near the Home indicator.
- Inspect standard light/dark, clear light/dark, and tinted Home Screen icons. Check the pixie silhouette, eye detail, clipping, and automatic system selection. A compiled `.icon` alone is not visual verification.

## Camera orientation and one-shutter capture

### Preview and saved orientation

1. With the phone upright, take a rear-camera photo of a scene containing a clear horizon and upright lettering. Check the live preview, inline draft, received Pixel, and a Permanent export.
2. Repeat with the front camera. The preview and saved capture intentionally mirror; they should agree and remain upright, with no unintended 90-degree rotation or upside-down result.
3. Flip rear/front several times. Leave Camera and return, open/close Settings, then capture again. Check rotation and focus after each transition.
4. Hold the phone at different angles before capture. Verify the camera-specific preview/capture rotation settles correctly. For video, orientation is set when recording begins; check that moving the phone afterward does not produce a corrupt file or a sudden incorrect transform.
5. Tap different focus points, try flash where supported, and inspect preview quality. Navigate away and confirm the camera releases when no longer needed.

### Tap, hold, release, and cancellation

1. Tap and release the shutter promptly. Exactly one photo should appear as an inline draft; no recording should start. Confirm there is no Photo/Video mode switch.
2. Hold the same shutter until recording begins. Check the recording indication and elapsed ring. Release after a few seconds; the completed video should become the inline draft and contain audio.
3. Hold beyond 20 seconds. Recording should stop at the cap and produce one completed draft. Releasing afterward must not trigger an additional photo or second recording.
4. While holding, move the finger outside the shutter and release. Touch tracking should still finish the same recording instead of leaving it running.
5. On a fresh microphone-permission request, release the shutter before answering. Then grant permission. The old request must not start a recording or produce a photo after release. Start another hold and confirm it works normally.
6. Deny microphone permission. Check the explanation, release the shutter, enable permission in Settings, and retry. An earlier callback must not revive a cancelled hold.
7. Background/lock the phone or otherwise cancel an active touch. An unfinished capture should be cancelled, with no late draft or apparent successful send. After returning, start a new capture and confirm the cancelled request cannot interfere with it.
8. Exercise repeated short taps/holds and the available VoiceOver shutter actions. A request still finishing should not admit an overlapping recording.

## Import and in-place composer

- Import JPEG/HEIC and MOV/MP4 files under **20 MiB**. Try an oversized file; expect a clear error without silent transcoding. Background during import, then return; an abandoned import should not replace a newer draft.
- After capture/import, confirm that the draft replaces the camera in place. Closing should return to live Camera without a separate modal capture page.
- Open the duration wheel and select 1–10, ∞, and Permanent. The wheel and recipient choices should remain in the same screen. The Permanent reminder should appear above that flow and explain retention/download accurately.
- Choose several available destinations and send. Check that each gets one queued/local copy. If a send is interrupted after an earlier copy was persisted, retrying should not duplicate that earlier copy. A selected friend who becomes unavailable should cause an explicit error rather than a false completion.
- Preview a video, switch apps, return, and close the draft. Audio should stop while inactive and after dismissal. Repeat captures/imports to check memory use, responsiveness, and warmth.

## My chat and disappearing viewing

1. Open Chats and verify **My chat** exists even with no friends or messages. Open it, type an unsent draft, go back, and reopen it. Switch pages and return. The draft should remain within the same running app session; persistence across a force-quit is not promised.
2. Send a text Pixel to My chat. It should appear in that conversation, open for one ∞ session, and become unavailable after closing. Back navigation should keep the conversation usable.
3. Use the conversation's camera button. Capture/import a photo or video; **My chat** should be preselected. Send it and verify it appears in that conversation.
4. Select **1 second** for a photo, send it to My chat, and open it. Its timer should begin when media appears, then close the view. Repeat with 5 and 10 seconds. Disappearing content should have no download button.
5. Close a fresh timed Pixel early using Close or a downward swipe. It must not reopen. Select **∞**, leave it visible longer than ten seconds, then close; it must also remain consumed.
6. During fresh disappearing views, test app switching, locking, and force-quitting separately. None should allow reopening the consumed Pixel afterward.
7. Choose **Permanent** below ∞. Test OK, Don't show again, and re-enabling **Show Permanent reminder** in Settings. Reopen the saved Pixel repeatedly, then download it using the upper-right control.
8. Inspect the exported original in Photos. Compare dimensions and actual media bytes when a computer is available; a thumbnail does not prove byte preservation. Delete the saved Pixel in Pixli and confirm a separate exported Photos copy remains.

## Glass chat pills, previews, and profiles

1. Receive a photo from one friend and a text from another. The photo thread should have a slowly pulsing blue ring, and the text thread a yellow ring. A mixed thread uses the newest unread event's ring and has both small status dots. Sending your own Pixel must not create an inbound badge.
2. Confirm the normal inbox uses two columns of pills, each with a circular avatar, name/preview, and chevron. Try a narrow screen, Larger Text, VoiceOver, Reduce Motion, and Reduce Transparency. Accessibility text sizes should use one column; Reduce Motion should stop the ring pulse and typing cycle.
3. Check that the photo circle is pixelated before opening. Tap that circle: the photo must open directly, and closing must return to the inbox. Tap the pill's name or arrow: the conversation must open instead. A consumed disappearing photo must not reopen or remain in the avatar.
4. Receive both a photo and text from the same friend. View the photo, then the text. The counts and ring should update independently. A Permanent photo should stop appearing in the circle after its first viewing while remaining reopenable in the conversation.
5. Watch a received text preview gently type/fade between the person's name and snippet. A snippet must not mark the text read or start its timer. Open/consume that text and verify its disappearing snippet is removed. Leave the inbox open across an expiry and check that the expired preview clears without refresh.
6. Start recording/sharing, background the app, open a viewer, or open Friends. Inbox previews should hide. Return to the inbox: only still-eligible content should reload. Do not treat pixelation as protection from a determined recipient or another camera.
7. Hold a friend's pill, select **Pin chat**, and verify it appears before My chat. Restart, receive new messages in other threads, and refresh the invitation; the pin should remain. **Unpin chat** should return it to ordinary activity ordering.
8. Set a profile photo in Settings. Try a large JPEG/HEIC and a rotated image; the result should be a small upright circular crop. The camera profile button, recipient circles, and My chat should update. Removing the photo should restore the fallback. Cancelling the picker or closing Settings during import must not apply a late selection.
9. Send a Pixel to a verified second phone. It should receive the chosen name/photo with that Pixel. Change or remove the photo and send another Pixel; the friend should update. An older delayed Pixel or old invitation must not roll back an already received newer profile. The QR invitation remains compact and does not contain the image.

## Stories: one bubble, ordered playback

1. Post three different photos to **My story**, choosing **Only me**. The Stories page should show **one** author bubble with three posts, not three separate tiles. Add a video to the same story and confirm it remains in that bubble.
2. Open the bubble. The first post should be the oldest, with segmented progress and a current/total count. Current photo metadata should autoplay each photo for five seconds and move forward.
3. Tap the right side to advance and the left side to return. At the first post, tapping left should restart it. Progress should restart with that post, and old timers must not skip the next post unexpectedly.
4. Play a short video. It should advance when playback ends; a longer imported video should advance by 20 seconds. It must not loop indefinitely. Close midway and confirm video/audio stop.
5. Reach the final post. The viewer should close. Reopen the bubble before expiry and confirm the sequence starts from the first still-available post. There should be no media-download control.
6. Receive multiple posts from a verified friend and another post from a second author. Expect one bubble per author. Bubble order follows each author's latest post; playback within a bubble is oldest first.
7. While one author's sequence is open, receive a new post from that author. The active sequence should remain stable; the new post appears when the bubble is reopened.
8. Post to one selected friend and verify an unselected friend does not receive it. The sender retains a local copy until expiry.
9. Verify 24-hour expiry using a controlled fixture or a full-time trial. Leave the Stories page open across expiry, then separately leave a viewer open across expiry. Expired content should disappear without waiting for manual refresh. Also test an unreadable post near expiry; loading failure must not extend the lifetime.
10. Background, lock, or start detected recording/screen sharing during a Story. Its viewer should close and release playback. Reopening an unexpired Story is allowed because Stories are repeatable.
11. On the first of three posts, tap the accessible **Delete story post** trash button. Leave confirmation open longer than five seconds. Playback and progress should remain paused on the selected post. Choose **Cancel**: that same post should restart. Open confirmation again and choose **Delete local copy**: only the selected post should disappear, and the viewer should advance once to the second post. Reopen the bubble and verify two posts remain.
12. Leave delete confirmation open across a post's 24-hour expiry. The expired media should clear behind the dialog without moving the captured deletion target to a later post. Confirm or cancel: the next unexpired post must remain intact. Deleting a received or sent local copy must not recall a copy already delivered to another phone.

Changing the phone clock is not proof of normal expiry and may affect authenticated timestamp checks. The Story viewer has no download control. Local deletion is not a remote-revocation command; delivered copies follow their original expiry in the standard app.

## Two-phone nearby delivery

1. Install the same release on two iPhones. Keep Wi-Fi/Bluetooth enabled and both phones unlocked.
2. Set different display names. On A, scan or paste B's invitation, compare its displayed code against B's own code, confirm **The codes match**, and add B. Repeat from B to A.
3. Enable **Nearby sharing** and grant Local Network access on both. Connect the known friend if needed.
4. Send an ordinary photo A→B. Confirm A changes from waiting to delivered only after B persists it. Open B's timed copy and verify its local disappearance.
5. Test B→A, video, text, ∞, and Permanent. Only Permanent media should expose download. Open the friend conversation and confirm its camera button preselects that friend.
6. Disable nearby sharing on B, send from A, then reconnect and retry. A should retain a queue while unavailable; B should receive one copy after reconnection.
7. Interrupt the connection immediately after receipt, then retry. Identical retransmission must not create another viewable copy or undo disappearance.
8. Try an unknown nearby phone without verified invitations. It must not become trusted automatically.
9. Remove a friend and verify that person's local Pixels and queued outgoing items are removed. A new identity on another device requires another invitation/code check.

## Capture and privacy behavior

Use harmless test media. The old **Experimental photo shield** setting is retired. Upgrade an installation that had it enabled and verify normal photo/Story viewing; no “Nice try.” blur should be visible in the app.

| Check | What to inspect |
| --- | --- |
| App switcher/background | Private media is covered; disappearing and Story sessions end |
| Recording already active | Disappearing Pixels and Story media are not revealed |
| Start recording/sharing during viewing | The protected viewer closes and video/audio stop |
| Ordinary screenshot | Inspect the saved image itself; a later notice cannot change or replace it |
| Previously enabled old photo shield | A disappearing photo displays normally before capture, with no blurred fallback |
| Previously enabled old shield, Stories | Each photo and back/forward transition displays normally |
| Inbox during recording/sharing | Photo hints and text snippets hide; no stale preview returns after it is consumed |
| Video capture | Verify recording/sharing detection closes disappearing playback; individual screenshot replacement is not provided |
| Permanent Pixel | Confirm intentionally permitted reopening and download |

Record exactly what iOS captures. Simulator results do not establish physical screenshot/recording behavior. Another camera can photograph displayed media, and the app cannot rewrite an already-saved screenshot.

## Optional internet mailbox

Perform these checks after deploying the supplied [mailbox service](../Server/README.md) on your own HTTPS host. No public endpoint is included.

1. Configure a mailbox on both phones using the host's server invitation key. Exchange updated invitations both ways.
2. Disable nearby sharing, keep Pixli open, and send across different networks. Verify foreground receipt and the sender's delivered state.
3. Close the receiving app, send another Pixel, and reopen. Retrieval should occur in the foreground; there is no active APNs wake-up or background-delivery guarantee.
4. Verify acknowledged server payloads are removed. Test expiry cleanup and confirm replaying identical bytes does not create another viewable message.
5. Interrupt upload, fetch, and acknowledgment separately. Reconnect and inspect queue/retry behavior without duplicate viewable content.
6. Test an invalid invitation key, revoked read token, full mailbox, expired packet, and unavailable host. The app should report failure or retain the queue instead of claiming delivery.
7. Remove a mailbox while its host is available. Confirm queued packets and access are revoked; exchange fresh invitations after reconnecting.

Server packets expire within 24 hours. The encrypted phone-side retry copy may remain for up to seven days until delivery or expiry; those are separate lifetimes.

## Reporting a problem

Include the release/build, iPhone/iOS version, installation method, steps, expected result, observed result, and whether nearby sharing or a mailbox was used. For camera orientation, specify front/rear, physical phone orientation, and whether the issue affects preview, draft, received media, or export. For capture protection, describe the actual saved screenshot/recording. Never include private keys, mailbox tokens, registration keys, or another person's invitation in a public issue.
