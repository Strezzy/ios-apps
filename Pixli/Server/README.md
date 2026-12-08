# Pixli temporary mailbox

This is an optional, self-hosted delivery service for the first Pixli build. **No relay is deployed or preconfigured in the app.** Nearby sharing works separately with both phones running Pixli. A configured relay allows an encrypted Pixel to wait for the other phone, and the app checks that mailbox while it is open.

The service has no Apple Push Notification credentials or background delivery implementation. It does not make an unsigned sideloaded iPhone app receive pushes. A future production deployment requires the appropriate signed app, entitlements, APNs provider setup, delivery monitoring, and review of the end-to-end protocol. iOS can suspend the app; this version does not promise delivery while it is closed.

## Local verification

Python 3.11 or later, standard library only:

```bash
python3 -m unittest discover -s Pixli/Server -p 'test_*.py' -v
```

The tests include a real HTTP server/client exchange, capability separation, deletion and replay behavior, expiry, persistence across restart, credential hashing, storage quotas, and rate limiting. They do not test production TLS or Apple's networking frameworks.

## HTTPS deployment

Run from this directory on your own host with Docker Compose and a domain pointing at that host:

```bash
cp .env.example .env
python3 -c 'import secrets; print(secrets.token_urlsafe(32))'
```

Put that generated value in `PIXLI_REGISTRATION_TOKEN` and set `PIXLI_HOST` to your domain. Keep `.env` private. Then:

```bash
docker compose up --build -d
```

Caddy obtains the HTTPS certificate. Only ports 80 and 443 are published; the mailbox port remains on the internal network. Avoid enabling HTTP access logging or hosting-provider backups/snapshots of the mailbox volume. The domain and host incur whatever costs your provider charges.

In Pixli, add the **HTTPS server address** and **registration key**. The key authorizes creation of a mailbox and is not retained by the app. The server returns independent random capabilities: a private read/delete token, and a drop token included in invitations shared with friends. Share your updated Pixli invitation after configuring a mailbox, and exchange updated invitations whenever mailbox details change. The app's public identity keys stay the same.

Each person's app needs its own mailbox for reliable two-way internet delivery and delivery receipts. If the original sender has no mailbox, it can still upload to a friend's mailbox, but its delivery confirmation must return over a nearby session. The sender retains its local encrypted outgoing copy until it verifies that confirmation.

**Security boundary:** possession of the drop token permits queueing bytes; possession of the read token permits downloading and acknowledging that mailbox. Neither token decrypts message contents. Invitations are intended for friends, not public posting. The app authenticates incoming messages against previously pinned and explicitly verified friend keys. The relay trusts its HTTPS host and deployment administrator only for availability and traffic handling; it cannot forge valid end-to-end messages or receipts.

## Protocol

All capability-bearing requests use `Authorization: Bearer <token>` over HTTPS. Tokens are never put in URLs. The app rejects redirects and does not cache responses.

| Method and path | Credential | Behavior |
| --- | --- | --- |
| `GET /health` | None | Protocol version and liveness only |
| `POST /v1/mailboxes` | Host registration key | Create a random mailbox and return read/drop capabilities once |
| `POST /v1/mailboxes/{id}/messages/{uuid}` | Drop token | Enqueue raw binary encrypted wire data; `X-Pixli-TTL` is 1–86400 seconds |
| `GET /v1/mailboxes/{id}/messages` | Read token | List up to 100 queued identifiers, lengths, and expirations |
| `GET /v1/mailboxes/{id}/messages/{uuid}` | Read token | Fetch raw wire bytes |
| `DELETE /v1/mailboxes/{id}/messages/{uuid}` | Read token | Acknowledge and delete bytes; retain a digest tombstone until expiry |
| `DELETE /v1/mailboxes/{id}` | Read token | Remove the mailbox, queue, tombstones, and credentials |

A message identifier is idempotent: an identical retransmission succeeds; different bytes with the same identifier are rejected. Deletion tombstones prevent a retry from recreating a message after it has been acknowledged. The app caches its original encrypted envelope for retries so its ciphertext remains identical.

The wire wrapper is one kind byte (`1` = encrypted Pixel, `2` = signed delivery receipt), a 64-character pseudonymous sender identity, then the core codec bytes. The host can observe this wrapper, the codec's public authenticated header, traffic timing, sizes, network addresses, and mailbox relationships. It has no plaintext media or private keys. This is encrypted content delivery, not an anonymity system.

For a valid incoming Pixel, Pixli decrypts and verifies it, saves it encrypted locally, and persists an encrypted receipt retry record before acknowledging server deletion. The original sender deletes its outgoing payload only after checking the recipient's signed receipt. Lost receipts lead to an idempotent retry of the original Pixel and another receipt. Invalid, unknown-sender, and expired packets can be discarded so they cannot indefinitely block the mailbox.

## Retention and limits

- Ciphertext expires after at most 24 hours on this host. The app can keep an encrypted outgoing retry copy until the Pixel's signed delivery expiry, at most seven days.
- Periodic cleanup runs every minute; ordinary requests also remove expired records.
- Maximum blob: 32 MiB plus the 65-byte wire wrapper; app media is separately capped at 20 MiB.
- Default mailbox payload quota: 128 MiB; total payload quota: 1 GiB.
- At most 1,000 mailboxes and 1,000 active message/tombstone identifiers per mailbox.
- Request concurrency, request time, per-source rate, and per-capability rate are bounded. Behind a proxy, the source-address bucket is shared; these defaults suit a small private trial, not a large public service.
- Credentials are stored as SHA-256 digests of random 256-bit tokens and checked with constant-time comparison.
- SQLite uses `secure_delete`, no write-ahead log, no configured backups, and a mode-0600 database.

Deletion removes the logical record and requests SQLite page cleanup. It **cannot guarantee forensic erasure from a provider's disks, snapshots, storage controller, or prior backups**. End-to-end encryption is the primary content protection. The server never receives the keys, and a hostile or misconfigured host may retain ciphertext despite the retention policy.

The initial implementation has not received an independent security audit. A public launch needs protocol review, deployment hardening, abuse handling, storage and traffic monitoring without logging message bodies, key recovery/rotation design, and real-device multi-network delivery tests.
