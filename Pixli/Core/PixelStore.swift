import Foundation
import Combine
import CryptoKit

@MainActor
final class PixelStore: ObservableObject {
    @Published private(set) var identity: PeerCard
    @Published private(set) var friends: [Friend] = []
    @Published private(set) var pixels: [StoredPixel] = []
    @Published var lastError: String?

    private struct Seen: Codable {
        let id: UUID
        let senderID: String
        let expiresAt: Date
        let digest: Data
        let digestVersion: Int?
    }
    private struct Snapshot: Codable {
        var version: Int = 1
        var identity: PeerCard
        var friends: [Friend]
        var pixels: [StoredPixel]
        var seen: [Seen]
        var profileUpdatedAt: Date?
    }
    private let directory: URL
    private let vault: IdentityVault
    private let crypto: PixelCrypto
    private let metadataKey: SymmetricKey
    private let now: () -> Date
    private var seen: [Seen] = []
    private var profileUpdatedAt: Date?
    private let metadataAAD = Data("Pixli.local.index.v1".utf8)

    init(directory: URL? = nil, vault: IdentityVault? = nil, now: @escaping () -> Date = Date.init) throws {
        let base = try directory ?? FileManager.default.url(for: .applicationSupportDirectory,
                                                            in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Pixli", isDirectory: true)
        self.directory = base
        self.vault = vault ?? IdentityVault()
        self.now = now
        try Self.prepareDirectory(base)
        try Self.prepareDirectory(base.appendingPathComponent("Pixels", isDirectory: true))
        try Self.prepareDirectory(base.appendingPathComponent("Outbox", isDirectory: true))
        let indexURL = base.appendingPathComponent("index.enc")
        let hasIndex = FileManager.default.fileExists(atPath: indexURL.path)
        let secrets = try self.vault.identity(createIfMissing: !hasIndex)
        crypto = try PixelCrypto(secrets: secrets)
        metadataKey = try self.vault.metadataKey(createIfMissing: !hasIndex)
        identity = crypto.card(displayName: "You")
        if hasIndex {
            let ciphertext = try Data(contentsOf: indexURL)
            let bytes = try AES.GCM.open(AES.GCM.SealedBox(combined: ciphertext), using: metadataKey, authenticating: metadataAAD)
            let snapshot = try PixelCoding.decoder.decode(Snapshot.self, from: bytes)
            guard snapshot.version == 1 else { throw PixliError.unsupportedVersion }
            try snapshot.identity.validate()
            guard snapshot.identity.id == identity.id else { throw PixliError.identityUnavailable }
            identity = snapshot.identity
            friends = snapshot.friends
            pixels = snapshot.pixels
            seen = snapshot.seen
            profileUpdatedAt = snapshot.profileUpdatedAt
            for friend in friends { try friend.card.validate() }
        } else {
            try persist(identity: identity, friends: [], pixels: [], seen: [])
        }
        // Mark-before-reveal means an interrupted session can never be reopened.
        let interrupted = pixels.filter { $0.state == .viewing && $0.isDisappearing }.map(\.id)
        for id in interrupted { try finishViewing(id) }
        try purgeExpired()
        try cleanClosedFiles()
        try cleanOrphanFiles()
    }

    func updateDisplayName(_ name: String) throws {
        let cleaned = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        var newIdentity = identity
        newIdentity.displayName = cleaned
        try newIdentity.validate()
        guard newIdentity.displayName != identity.displayName else { return }
        guard newIdentity.displayName.utf8.count <= 256 else { throw PixliError.invalidInvitation }
        let updatedAt = nextProfileTimestamp()
        try persist(identity: newIdentity, friends: friends, pixels: pixels, seen: seen, profileUpdatedAt: updatedAt)
        identity = newIdentity
        profileUpdatedAt = updatedAt
    }

    func updateAvatar(_ data: Data?) throws {
        if let data { try ProfileAvatar.validate(data) }
        guard data != identity.avatarJPEG else { return }
        var newIdentity = identity
        newIdentity.avatarJPEG = data
        let updatedAt = nextProfileTimestamp()
        try persist(identity: newIdentity, friends: friends, pixels: pixels, seen: seen, profileUpdatedAt: updatedAt)
        identity = newIdentity
        profileUpdatedAt = updatedAt
    }

    func updateMailbox(relayURL: String?, mailboxID: String?, dropToken: String?) throws {
        var newIdentity = identity
        newIdentity.relayURL = relayURL
        newIdentity.mailboxID = mailboxID
        newIdentity.dropToken = dropToken
        try newIdentity.validate()
        try persist(identity: newIdentity, friends: friends, pixels: pixels, seen: seen)
        identity = newIdentity
    }

    /// Importing an invitation pins both keys. Display names never select or replace keys.
    func addFriend(_ card: PeerCard, verified: Bool = true) throws {
        try card.validate()
        guard card.id != identity.id else { return }
        var updated = friends
        if let index = updated.firstIndex(where: { $0.id == card.id }) {
            guard updated[index].card.agreementPublicKey == card.agreementPublicKey,
                  updated[index].card.signingPublicKey == card.signingPublicKey else { throw PixliError.duplicateIdentity }
            var refreshed = card
            // An old invitation may refresh routing, but cannot roll back a
            // newer authenticated name/photo or its independent revision.
            if updated[index].profileUpdatedAt != nil {
                refreshed.displayName = updated[index].card.displayName
                refreshed.avatarJPEG = updated[index].card.avatarJPEG
            } else {
                refreshed.avatarJPEG = card.avatarJPEG ?? updated[index].card.avatarJPEG
            }
            updated[index].card = refreshed
            updated[index].verified = verified || updated[index].verified
        } else {
            guard updated.count < 500 else { throw PixliError.storage("The friend limit has been reached.") }
            updated.append(Friend(card: card, verified: verified, addedAt: now()))
        }
        try persist(identity: identity, friends: updated, pixels: pixels, seen: seen)
        friends = updated
    }

    func removeFriend(_ id: String) throws {
        let updated = friends.filter { $0.id != id }
        try persist(identity: identity, friends: updated, pixels: pixels, seen: seen)
        friends = updated
        // Remove queued originals and received content for this identity.
        for pixel in pixels.filter({ $0.senderID == id || $0.recipientID == id }) { try delete(pixel.id) }
    }

    /// Inbox placement is local preference data in the existing encrypted index.
    func setPinned(_ isPinned: Bool, friendID: String) throws {
        guard let index = friends.firstIndex(where: { $0.id == friendID }) else { throw PixliError.unknownFriend }
        guard friends[index].isPinned != isPinned else { return }
        var updated = friends
        updated[index].pinnedAt = isPinned ? now() : nil
        try persist(identity: identity, friends: updated, pixels: pixels, seen: seen)
        friends = updated
    }

    func compose(data: Data, kind: PixelKind, filename: String, lifetime: PixelLifetime,
                 isStory: Bool = false, recipientID: String) throws -> PixelPayload {
        guard friends.contains(where: { $0.id == recipientID && $0.verified }) else { throw PixliError.unknownFriend }
        // Legacy names or a rolled-back clock must not make optional profile
        // propagation block an otherwise valid message.
        let current = now()
        let candidate = PeerProfile(displayName: identity.displayName, avatarJPEG: identity.avatarJPEG,
                                    updatedAt: profileUpdatedAt ?? Date(timeIntervalSince1970: 0))
        let profile: PeerProfile?
        do { try candidate.validate(now: current); profile = candidate }
        catch { profile = nil }
        let payload = PixelPayload(createdAt: current, lifetime: lifetime, kind: kind, data: data, filename: filename,
                                   isStory: isStory, senderProfile: profile)
        try save(payload, sender: identity, outgoing: true, recipientID: recipientID)
        return payload
    }

    func saveForSelf(data: Data, kind: PixelKind, filename: String, lifetime: PixelLifetime,
                     isStory: Bool = false) throws -> PixelPayload {
        let payload = PixelPayload(createdAt: now(), lifetime: lifetime, kind: kind, data: data, filename: filename, isStory: isStory)
        try save(payload, sender: identity, outgoing: false, recipientID: identity.id)
        return payload
    }

    /// Only call after decrypt has authenticated the wire envelope. Persists before returning.
    @discardableResult
    func ingest(_ payload: PixelPayload, from sender: PeerCard) throws -> Bool {
        try requirePinned(sender)
        try payload.validate(now: now())
        if let existing = seen.first(where: { $0.id == payload.id && $0.senderID == sender.id }) {
            let matches = existing.digest == (try payloadDigest(payload))
            // A v0.2 receiver ignored unknown profile metadata before hashing.
            // Limit that compatibility fallback to its unversioned tombstones.
            var matchesLegacy = false
            if !matches && existing.digestVersion == nil {
                var legacyPayload = payload
                legacyPayload.senderProfile = nil
                matchesLegacy = existing.digest == (try payloadDigest(legacyPayload))
            }
            guard abs(existing.expiresAt.timeIntervalSince(payload.expiresAt)) < 0.002,
                  matches || matchesLegacy else { throw PixliError.invalidMessage }
            return false
        }
        if let existing = pixels.first(where: { $0.id == payload.id }) {
            guard existing.senderID == sender.id else { throw PixliError.invalidMessage }
            return false
        }
        try save(payload, sender: sender, outgoing: false, recipientID: identity.id)
        return true
    }

    func load(_ id: UUID) throws -> PixelPayload {
        guard let record = pixels.first(where: { $0.id == id }) else { throw PixliError.missingPixel }
        guard record.state != .opened && record.state != .delivered && record.state != .viewing else { throw PixliError.alreadyOpened }
        guard !shouldExpire(record, at: now()) else { throw PixliError.expired }
        let key = try vault.pixelKey(id)
        let bytes = try Data(contentsOf: pixelURL(id))
        let plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: bytes), using: key, authenticating: pixelAAD(id))
        let payload = try PixelCoding.decoder.decode(PixelPayload.self, from: plaintext)
        try payload.validate(now: now(), allowExpired: record.lifetime.isPermanent && !record.isStory && !record.outgoing)
        guard payload.id == record.id, payload.kind == record.kind, payload.lifetime == record.lifetime,
              payload.isStory == record.isStory, payload.filename == record.filename,
              abs(payload.createdAt.timeIntervalSince(record.createdAt)) < 0.002,
              abs(payload.expiresAt.timeIntervalSince(record.expiresAt)) < 0.002 else { throw PixliError.invalidMessage }
        return payload
    }

    /// A volatile inbox preview never marks a Pixel read or starts its viewing lifetime.
    /// Callers must clear the returned plaintext on inactivity, expiry, or consumption;
    /// it must not be written to a thumbnail/text cache on disk.
    func previewPayload(_ id: UUID) throws -> PixelPayload {
        guard let record = pixels.first(where: { $0.id == id }) else { throw PixliError.missingPixel }
        guard record.canOpenInChat(at: now()), record.kind == .photo || record.kind == .text,
              record.kind != .photo || record.openedAt == nil else {
            throw PixliError.missingPixel
        }
        return try load(id)
    }

    /// The consumed marker is committed before plaintext can reach a viewer.
    func beginViewing(_ id: UUID) throws -> PixelPayload {
        let payload = try load(id)
        guard let index = pixels.firstIndex(where: { $0.id == id }), !pixels[index].outgoing else { throw PixliError.invalidMessage }
        if pixels[index].isDisappearing || pixels[index].openedAt == nil {
            var updated = pixels
            if updated[index].isDisappearing { updated[index].state = .viewing }
            updated[index].openedAt = updated[index].openedAt ?? now()
            try persist(identity: identity, friends: friends, pixels: updated, seen: seen)
            pixels = updated
        }
        return payload
    }

    func finishViewing(_ id: UUID) throws {
        guard let index = pixels.firstIndex(where: { $0.id == id }), pixels[index].isDisappearing else { return }
        guard pixels[index].state == .viewing || pixels[index].state == .opened else { return }
        var updated = pixels
        updated[index].state = .opened
        try persist(identity: identity, friends: friends, pixels: updated, seen: seen)
        pixels = updated
        try destroyPayload(id)
    }

    func finishAllViewing() throws {
        for item in pixels.filter({ $0.state == .viewing }) { try finishViewing(item.id) }
    }

    /// A tombstone is committed before deletion so a failed cleanup cannot reopen content.
    func delete(_ id: UUID) throws {
        guard let index = pixels.firstIndex(where: { $0.id == id }) else { return }
        var updated = pixels
        updated[index].state = .opened
        updated[index].openedAt = updated[index].openedAt ?? now()
        try persist(identity: identity, friends: friends, pixels: updated, seen: seen)
        pixels = updated
        try destroyPayload(id)
    }

    func markDelivered(_ id: UUID) throws {
        guard let index = pixels.firstIndex(where: { $0.id == id }), pixels[index].outgoing else { throw PixliError.invalidReceipt }
        guard pixels[index].state == .queued || pixels[index].state == .delivered else { throw PixliError.invalidReceipt }
        var updated = pixels
        updated[index].state = .delivered
        try persist(identity: identity, friends: friends, pixels: updated, seen: seen)
        pixels = updated
        try destroyPayload(id)
    }

    func encrypt(_ payload: PixelPayload, to recipient: PeerCard) throws -> Data {
        try requirePinned(recipient)
        guard let record = pixels.first(where: { $0.id == payload.id }), record.outgoing,
              record.recipientID == recipient.id, record.state == .queued else { throw PixliError.invalidMessage }
        try payload.validate(now: now())
        let cache = envelopeURL(payload.id, recipientID: recipient.id)
        if FileManager.default.fileExists(atPath: cache.path) {
            let bytes = try Data(contentsOf: cache)
            guard try crypto.validateOutbound(bytes, to: recipient, now: now()) == payload.id else { throw PixliError.invalidMessage }
            return bytes
        }
        let persistedPayload = try load(payload.id)
        let bytes = try crypto.seal(persistedPayload, to: recipient, now: now())
        try Self.protectedWrite(bytes, to: cache)
        return bytes
    }

    func decrypt(_ data: Data, from sender: PeerCard) throws -> PixelPayload {
        try requirePinned(sender)
        return try crypto.open(data, from: sender, now: now())
    }
    nonisolated static func senderID(in data: Data) throws -> String { try PixelCrypto.senderID(in: data) }

    func makeReceipt(for id: UUID, to recipient: PeerCard) throws -> Data {
        try requirePinned(recipient)
        guard pixels.contains(where: { $0.id == id && !$0.outgoing && $0.senderID == recipient.id }) ||
                seen.contains(where: { $0.id == id && $0.senderID == recipient.id }) else { throw PixliError.invalidReceipt }
        return try crypto.makeReceipt(for: id, to: recipient, now: now())
    }
    func verifyReceipt(_ data: Data, from sender: PeerCard) throws -> UUID {
        try requirePinned(sender)
        return try crypto.verifyReceipt(data, from: sender, now: now())
    }
    @discardableResult
    func applyReceipt(_ data: Data, from sender: PeerCard) throws -> UUID {
        let id = try verifyReceipt(data, from: sender)
        guard pixels.contains(where: { $0.id == id && $0.outgoing && $0.recipientID == sender.id }) else { throw PixliError.invalidReceipt }
        try markDelivered(id)
        return id
    }

    func purgeExpired() throws {
        let current = now()
        let expired = pixels.filter { shouldExpire($0, at: current) && $0.state != .opened && $0.state != .delivered }.map(\.id)
        for id in expired { try delete(id) }
        for record in pixels where (record.state == .opened || record.state == .delivered) && record.expiresAt <= current { try destroyPayload(record.id) }
        let liveSeen = seen.filter { $0.expiresAt > current }
        // Remove old tombstones only after their signed delivery expiry prevents replay.
        let retained = pixels.filter { ($0.state != .opened && $0.state != .delivered) || $0.expiresAt > current }
        if liveSeen.count != seen.count || retained.count != pixels.count {
            try persist(identity: identity, friends: friends, pixels: retained, seen: liveSeen)
            seen = liveSeen
            pixels = retained
        }
    }

    private func save(_ payload: PixelPayload, sender: PeerCard, outgoing: Bool, recipientID: String?) throws {
        try payload.validate(now: now())
        guard !pixels.contains(where: { $0.id == payload.id }), pixels.count < 10_000 else { throw PixliError.invalidMessage }
        let key = try vault.pixelKey(payload.id, createIfMissing: true)
        let bytes = try PixelCoding.encoder.encode(payload)
        guard let encrypted = try AES.GCM.seal(bytes, using: key, authenticating: pixelAAD(payload.id)).combined else { throw PixliError.invalidMessage }
        let record = StoredPixel(id: payload.id, senderID: sender.id, senderName: payload.senderProfile?.displayName ?? sender.displayName,
                                 recipientID: recipientID, outgoing: outgoing, kind: payload.kind, lifetime: payload.lifetime,
                                 createdAt: payload.createdAt, expiresAt: payload.expiresAt, filename: payload.filename,
                                 isStory: payload.isStory, state: outgoing ? .queued : .available)
        let updated = (pixels + [record]).sorted { $0.createdAt > $1.createdAt }
        var updatedFriends = friends
        if !outgoing, let profile = payload.senderProfile,
           let friendIndex = updatedFriends.firstIndex(where: { $0.id == sender.id }),
           profile.updatedAt > (updatedFriends[friendIndex].profileUpdatedAt ?? .distantPast) {
            updatedFriends[friendIndex].card.displayName = profile.displayName
            updatedFriends[friendIndex].card.avatarJPEG = profile.avatarJPEG
            updatedFriends[friendIndex].profileUpdatedAt = profile.updatedAt
        }
        var updatedSeen = seen
        if !outgoing {
            updatedSeen.append(Seen(id: payload.id, senderID: sender.id, expiresAt: payload.expiresAt,
                                    digest: try payloadDigest(payload), digestVersion: 2))
        }
        do {
            try Self.protectedWrite(encrypted, to: pixelURL(payload.id))
            try persist(identity: identity, friends: updatedFriends, pixels: updated, seen: updatedSeen)
        } catch {
            try? vault.removePixelKey(payload.id)
            try? FileManager.default.removeItem(at: pixelURL(payload.id))
            throw error
        }
        pixels = updated
        seen = updatedSeen
        friends = updatedFriends
    }

    private func requirePinned(_ card: PeerCard) throws {
        try card.validate()
        guard let friend = friends.first(where: { $0.id == card.id && $0.verified }),
              friend.card.agreementPublicKey == card.agreementPublicKey,
              friend.card.signingPublicKey == card.signingPublicKey else { throw PixliError.unknownFriend }
    }
    private func shouldExpire(_ record: StoredPixel, at date: Date) -> Bool {
        if record.isStory || record.outgoing || record.isDisappearing { return record.expiresAt <= date }
        return false
    }
    private func nextProfileTimestamp() -> Date {
        max(now(), profileUpdatedAt?.addingTimeInterval(0.001) ?? .distantPast)
    }
    private func persist(identity: PeerCard, friends: [Friend], pixels: [StoredPixel], seen: [Seen], profileUpdatedAt: Date? = nil) throws {
        let snapshot = Snapshot(identity: identity, friends: friends, pixels: pixels, seen: seen,
                                profileUpdatedAt: profileUpdatedAt ?? self.profileUpdatedAt)
        let plaintext = try PixelCoding.encoder.encode(snapshot)
        guard let encrypted = try AES.GCM.seal(plaintext, using: metadataKey, authenticating: metadataAAD).combined else { throw PixliError.invalidMessage }
        try Self.protectedWrite(encrypted, to: directory.appendingPathComponent("index.enc"))
    }
    private func payloadDigest(_ payload: PixelPayload) throws -> Data {
        Data(SHA256.hash(data: try PixelCoding.encoder.encode(payload)))
    }
    private func pixelURL(_ id: UUID) -> URL { directory.appendingPathComponent("Pixels/\(id.uuidString.lowercased()).enc") }
    private func pixelAAD(_ id: UUID) -> Data { Data("Pixli.local.pixel.v1/\(id.uuidString.lowercased())".utf8) }
    private func envelopeURL(_ id: UUID, recipientID: String) -> URL {
        directory.appendingPathComponent("Outbox/\(id.uuidString.lowercased())-\(recipientID).wire")
    }
    private func destroyPayload(_ id: UUID) throws {
        // Destroy the per-item key first. Removing a file is not a physical disk-wipe guarantee.
        try vault.removePixelKey(id)
        let file = pixelURL(id)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        let outbox = directory.appendingPathComponent("Outbox", isDirectory: true)
        for item in try FileManager.default.contentsOfDirectory(at: outbox, includingPropertiesForKeys: nil) where item.lastPathComponent.hasPrefix(id.uuidString.lowercased() + "-") {
            try FileManager.default.removeItem(at: item)
        }
    }
    private func cleanClosedFiles() throws {
        for item in pixels where item.state == .opened || item.state == .delivered { try destroyPayload(item.id) }
    }
    private func cleanOrphanFiles() throws {
        let known = Set(pixels.map(\.id))
        let media = directory.appendingPathComponent("Pixels", isDirectory: true)
        for file in try FileManager.default.contentsOfDirectory(at: media, includingPropertiesForKeys: nil) {
            guard file.pathExtension == "enc", let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), !known.contains(id) else { continue }
            try vault.removePixelKey(id)
            try FileManager.default.removeItem(at: file)
        }
        let outbox = directory.appendingPathComponent("Outbox", isDirectory: true)
        for file in try FileManager.default.contentsOfDirectory(at: outbox, includingPropertiesForKeys: nil) {
            guard file.pathExtension == "wire", let id = UUID(uuidString: String(file.lastPathComponent.prefix(36))), !known.contains(id) else { continue }
            try FileManager.default.removeItem(at: file)
        }
    }
    private static func prepareDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        var resourceURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try resourceURL.setResourceValues(values)
    }
    private static func protectedWrite(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        var resourceURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try resourceURL.setResourceValues(values)
    }
}
