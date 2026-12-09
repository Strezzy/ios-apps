# Pixli protocol v1 and local storage

This first version uses Apple CryptoKit primitives. It has not had an independent security audit. It is a prototype messaging protocol and does not implement the Signal Double Ratchet, post-compromise security, or forward secrecy after compromise of the recipient's long-term agreement key. Use test content until the implementation and device behavior have been reviewed.

## Identities and invitations

Each installation generates independent X25519 agreement and Ed25519 signing private keys. Both are stored together in Keychain with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, never synced to iCloud Keychain. An invitation contains the corresponding public keys, a display name, and optionally an HTTPS mailbox address and a drop capability. Its identity is a SHA-256 digest of a protocol domain and both public keys. The user explicitly imports an invitation; subsequent messages must match the pinned keys. Names do not select keys. Compare the displayed fingerprints using a separate trusted channel when the invitation's origin is uncertain.

The mailbox drop capability is shared with the recipient's friends so they can deposit ciphertext. It is not the private mailbox read token and cannot decrypt messages. Friend invitations should not be posted publicly. Remote mailbox ownership and transport account settings are covered in the server documentation.

## Message envelope

The wire format is `PXLI1`, a four-byte big-endian header length, a bounded canonical JSON header, AES-GCM combined ciphertext, and a 64-byte Ed25519 signature. Media bytes are encoded once, inside the encrypted binary payload; there is no base64 expansion of the original on the wire. Header JSON uses sorted keys and integer millisecond timestamps.

The header contains a protocol version, both identity identifiers, message UUID, creation and delivery-expiry times, an ephemeral X25519 public key, and a 32-byte random HKDF salt. Each encryption uses a fresh ephemeral agreement key. HKDF-SHA256 binds the shared secret to the whole header and a protocol-specific domain, producing a 256-bit AES key. The complete header is AEAD additional authenticated data. A separate signature domain binds every byte of the header and ciphertext to the sender's signing key. Recipient identity, pinned sender, signature, expiry, size bounds, and encrypted/header metadata agreement are checked before ingest.

Original media is capped at 20 MiB. Envelopes are capped at 32 MiB, metadata/header blocks at 4 KiB, and text messages at 32 KiB. Filenames cannot contain path traversal. Undelivered messages expire within seven days. Stories always expire within 24 hours. These limits apply to authenticated messages as well as transport input.

### Optional profiles in version 0.3

An optional `senderProfile` lives inside authenticated encrypted payload metadata. It carries a display name, optional JPEG avatar, and revision timestamp. Avatars are at most 96 pixels per dimension and 2,048 bytes; the existing 4 KiB metadata limit is still enforced. Locally selected photos are downsampled, center-cropped, and re-encoded without source metadata. The v1 wire framing and signature/AEAD rules do not change. Legacy payloads with no profile remain valid, and older clients ignore the optional field.

Only a message authenticated against already pinned keys may update a received profile. A strictly newer revision replaces the name/photo; a present profile with no avatar explicitly clears it. Missing metadata, duplicate messages, and older revisions never roll a profile backward. Invitation refreshes may update routing but preserve an authenticated profile, and invitation parsing strips any supplied avatar. Profile photos are omitted from public QR invitations.

## Delivery receipts and replay

A receipt has a separate signing domain, explicit `persisted` purpose, message UUID, both identities, and expiry. It is created only after an incoming message has been persisted. The sender accepts it only from the pinned, intended recipient for a corresponding queued outgoing Pixel. Transport keeps pending receipts durable so a failed reverse connection can retry.

The store retains incoming message UUIDs, sender identifiers, content digests, and signed expiry times. An exact duplicate is acknowledged without creating another viewable message; a changed payload under a seen UUID is rejected. One-time-view tombstones remain until the original delivery expiry, when any replay is already rejected by the authenticated expiry check.

New replay records bind the full profile-bearing payload. An optional digest version distinguishes those records from pre-0.3 snapshots. Only a legacy record may compare its original profile-free digest after upgrade, because older decoders discarded the then-unknown profile field. That compatibility path acknowledges a duplicate without applying any profile or creating content.

## Device storage and disappearance

Metadata is encrypted using a separate AES-GCM key. Each media file has its own random AES-GCM key stored in Keychain. Metadata and media files use complete file protection and are excluded from app backups. Outbox ciphertext is already encrypted for its intended recipient and receives the same file protection and backup exclusion.

Before a disappearing Pixel's plaintext is returned to the viewer, its `viewing` marker is atomically committed. Closing the viewer commits a tombstone, destroys the per-item Keychain key, and removes the media and queued ciphertext files. Startup consumes any interrupted `viewing` session. Cleanup failures are surfaced and the tombstone prevents reopening. A sender's queued source is deleted only after a valid intended-recipient receipt; expired queued sources are also removed.

Permanent received Pixels remain until explicit deletion, even after their original delivery expiry. Stories are repeat-viewable only within their 24-hour window. Saving to Photos creates a copy outside Pixli's retention rules.

Inbox pins and profile fields are optional fields in the encrypted index. Permanent Pixels now persist their first `openedAt` for unread/thumbnail eligibility without consuming the media. The read-only inbox preview path rejects outgoing, Story, consumed, and expired disappearing records; photo hints additionally require an unopened record. Reading a preview does not mutate the index or start viewing. The UI retains only a tiny pixelated image and bounded text snippet, writes no plaintext preview files, and hides/clears preview state on source changes, covering, capture, or inactivity. Work already decoding in memory may finish after cancellation, but its result cannot be republished after eligibility changes.

Deleting files is not a guarantee that physical flash cells were overwritten. The app cannot guarantee erasure of RAM remnants, system copies, a recipient's modified client, photos taken with another camera, or material the recipient exported. Screenshot/recording protections have separate platform limitations and are not part of the cryptographic guarantees.
