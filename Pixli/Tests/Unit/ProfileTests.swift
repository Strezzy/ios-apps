import XCTest
import UIKit
import CryptoKit
@testable import Pixli

final class ProfileTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor
    private func avatar(width: Int = 64, color: UIColor = .systemBlue) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: CGFloat(width), height: CGFloat(width)), format: format)
        let image = renderer.image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(width)))
        }
        return try XCTUnwrap(image.jpegData(compressionQuality: 0.45))
    }

    @MainActor
    private func temporaryStore(now: @escaping () -> Date) throws -> (PixelStore, URL, IdentityVault) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Pixli-profile-tests-\(UUID().uuidString)", isDirectory: true)
        let vault = IdentityVault(inMemory: true)
        return (try PixelStore(directory: directory, vault: vault, now: now), directory, vault)
    }

    /// Construct genuine older encrypted-index shapes to exercise upgrade paths.
    @MainActor
    private func rewriteSnapshot(at directory: URL, vault: IdentityVault, change: (inout [String: Any]) throws -> Void) throws {
        let url = directory.appendingPathComponent("index.enc")
        let key = try vault.metadataKey()
        let aad = Data("Pixli.local.index.v1".utf8)
        let ciphertext = try Data(contentsOf: url)
        let plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: ciphertext), using: key, authenticating: aad)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: plaintext) as? [String: Any])
        try change(&object)
        let bytes = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let encrypted = try XCTUnwrap(AES.GCM.seal(bytes, using: key, authenticating: aad).combined)
        try encrypted.write(to: url, options: .atomic)
    }

    func testAvatarValidationRejectsMalformedOversizedDimensionsAndNonJPEGImages() async throws {
        try await MainActor.run {
            let jpeg = try avatar()
            XCTAssertLessThanOrEqual(jpeg.count, ProfileAvatar.maximumBytes)
            XCTAssertNoThrow(try ProfileAvatar.validate(jpeg))
            XCTAssertThrowsError(try ProfileAvatar.validate(Data(jpeg.prefix(20))))
            XCTAssertThrowsError(try ProfileAvatar.validate(jpeg + Data(repeating: 0, count: ProfileAvatar.maximumBytes)))
            let tooWide = try avatar(width: ProfileAvatar.maximumDimension + 1)
            XCTAssertLessThanOrEqual(tooWide.count, ProfileAvatar.maximumBytes)
            XCTAssertThrowsError(try ProfileAvatar.validate(tooWide))
            let png = try XCTUnwrap(UIImage(data: jpeg)?.pngData())
            XCTAssertThrowsError(try ProfileAvatar.validate(png))
        }
    }

    func testCompactInvitationOmitsAvatarWithoutChangingKeyIdentityOrLegacyDefaults() async throws {
        try await MainActor.run {
            let crypto = try PixelCrypto(secrets: IdentityVault(inMemory: true).identity())
            var card = crypto.card(displayName: "Ari")
            let compactInvitation = card.invitation
            let identity = card.id
            card.avatarJPEG = try avatar()
            try card.validate()
            XCTAssertEqual(card.id, identity)
            XCTAssertEqual(card.invitation, compactInvitation)
            let decoded = try PeerCard.parseInvitation(card.invitation)
            XCTAssertEqual(decoded.id, identity)
            XCTAssertNil(decoded.avatarJPEG)
            let imageInjectedInvitation = String(decoding: try PixelCoding.encoder.encode(card), as: UTF8.self)
            XCTAssertNil(try PeerCard.parseInvitation(imageInjectedInvitation).avatarJPEG)

            // These are exactly the three fields in a pre-pinning friend record.
            let cardObject = try JSONSerialization.jsonObject(with: PixelCoding.encoder.encode(decoded))
            let legacyFriend = try JSONSerialization.data(withJSONObject: [
                "card": cardObject, "verified": true, "addedAt": date.timeIntervalSince1970 * 1000
            ])
            let friend = try PixelCoding.decoder.decode(Friend.self, from: legacyFriend)
            XCTAssertFalse(friend.isPinned)
            XCTAssertNil(friend.profileUpdatedAt)
            XCTAssertNil(friend.card.avatarJPEG)
        }
    }

    func testBoundedProfileAndLegacyMessagesRoundTripWithinV1MetadataBudget() async throws {
        var photo = try await MainActor.run { try avatar() }
        XCTAssertLessThanOrEqual(photo.count, ProfileAvatar.maximumBytes)
        // JPEG permits trailing bytes; exercise the maximum accepted byte budget.
        photo.append(Data(repeating: 0, count: max(0, ProfileAvatar.maximumBytes - photo.count)))
        try ProfileAvatar.validate(photo)
        let alice = try PixelCrypto(secrets: IdentityVault(inMemory: true).identity())
        let bob = try PixelCrypto(secrets: IdentityVault(inMemory: true).identity())
        let aliceCard = alice.card(displayName: "Alice"), bobCard = bob.card(displayName: "Bob")
        let profile = PeerProfile(displayName: String(repeating: "é", count: 40), avatarJPEG: photo, updatedAt: date)
        let payload = PixelPayload(createdAt: date, lifetime: .permanent, kind: .text, data: Data("hello".utf8),
                                   filename: String(repeating: "a", count: 176) + ".txt", senderProfile: profile)
        let wire = try alice.seal(payload, to: bobCard, now: date)
        XCTAssertEqual(wire.prefix(5), Data("PXLI1".utf8))
        XCTAssertLessThan(wire.count, payload.data.count + 4096)
        XCTAssertNil(wire.range(of: Data(profile.displayName.utf8)))
        XCTAssertNil(wire.range(of: photo))
        let received = try bob.open(wire, from: aliceCard, now: date)
        XCTAssertEqual(received.senderProfile?.displayName, profile.displayName)
        XCTAssertEqual(received.senderProfile?.avatarJPEG, photo)
        XCTAssertEqual(received.data, payload.data)

        let legacy = PixelPayload(createdAt: date, lifetime: .one, kind: .text, data: Data("old client".utf8), filename: "message.txt")
        let oldWire = try alice.seal(legacy, to: bobCard, now: date)
        XCTAssertNil(try bob.open(oldWire, from: aliceCard, now: date).senderProfile)
        let legacyObject = try XCTUnwrap(JSONSerialization.jsonObject(with: PixelCoding.encoder.encode(legacy)) as? [String: Any])
        XCTAssertNil(legacyObject["senderProfile"])
        XCTAssertNil(try PixelCoding.decoder.decode(PixelPayload.self, from: JSONSerialization.data(withJSONObject: legacyObject)).senderProfile)

        let pathologicalName = "a" + String(repeating: "\u{301}", count: 300)
        XCTAssertThrowsError(try PeerProfile(displayName: pathologicalName, avatarJPEG: nil, updatedAt: date).validate(now: date))
        XCTAssertThrowsError(try PeerProfile(displayName: "Future", avatarJPEG: nil, updatedAt: date.addingTimeInterval(301)).validate(now: date))
    }

    func testAuthenticatedProfilesIgnoreOlderMessagesAndPersistExplicitAvatarClearing() async throws {
        try await MainActor.run {
            var time = date
            let (alice, aliceDirectory, aliceVault) = try temporaryStore(now: { time })
            let (bob, bobDirectory, bobVault) = try temporaryStore(now: { time })
            defer { for directory in [aliceDirectory, bobDirectory] { try? FileManager.default.removeItem(at: directory) } }
            let firstAvatar = try avatar(color: .systemBlue)
            let secondAvatar = try avatar(color: .systemRed)
            try alice.updateDisplayName("Alice")
            try alice.updateAvatar(firstAvatar)
            let oldInvitation = try PeerCard.parseInvitation(alice.identity.invitation)
            try alice.addFriend(bob.identity)
            try bob.addFriend(oldInvitation)
            try bob.setPinned(true, friendID: alice.identity.id)
            let pin = bob.friends.first?.pinnedAt
            let originalID = alice.identity.id
            let older = try alice.compose(data: Data("older".utf8), kind: .text, filename: "message.txt", lifetime: .permanent, recipientID: bob.identity.id)
            time = time.addingTimeInterval(1)
            try alice.updateDisplayName("Alicia")
            try alice.updateAvatar(secondAvatar)
            let newer = try alice.compose(data: Data("newer".utf8), kind: .text, filename: "message.txt", lifetime: .permanent, recipientID: bob.identity.id)
            let newestWire = try alice.encrypt(newer, to: bob.identity)
            let newestDecoded = try bob.decrypt(newestWire, from: oldInvitation)
            XCTAssertTrue(try bob.ingest(newestDecoded, from: oldInvitation))
            XCTAssertEqual(bob.pixels.first?.senderName, "Alicia")
            let oldWire = try alice.encrypt(older, to: bob.identity)
            XCTAssertTrue(try bob.ingest(bob.decrypt(oldWire, from: alice.identity), from: alice.identity))
            XCTAssertEqual(bob.friends.first?.card.displayName, "Alicia")
            XCTAssertEqual(bob.friends.first?.card.avatarJPEG, secondAvatar)
            XCTAssertEqual(bob.friends.first?.id, originalID)
            XCTAssertEqual(bob.friends.first?.verified, true)
            XCTAssertEqual(bob.friends.first?.pinnedAt, pin)
            XCTAssertFalse(try bob.ingest(newestDecoded, from: alice.identity))

            try bob.addFriend(oldInvitation)
            XCTAssertEqual(bob.friends.first?.card.displayName, "Alicia")
            XCTAssertEqual(bob.friends.first?.card.avatarJPEG, secondAvatar)
            var injected = oldInvitation
            injected.avatarJPEG = firstAvatar
            try bob.addFriend(injected)
            XCTAssertEqual(bob.friends.first?.card.avatarJPEG, secondAvatar)
            let legacy = PixelPayload(createdAt: time, lifetime: .permanent, kind: .text, data: Data("legacy".utf8), filename: "message.txt")
            let oldClient = try PixelCrypto(secrets: aliceVault.identity())
            let legacyWire = try oldClient.seal(legacy, to: bob.identity, now: time)
            XCTAssertTrue(try bob.ingest(bob.decrypt(legacyWire, from: alice.identity), from: alice.identity))
            XCTAssertEqual(bob.friends.first?.card.avatarJPEG, secondAvatar)

            time = time.addingTimeInterval(1)
            try alice.updateAvatar(nil)
            let clearing = try alice.compose(data: Data("clear photo".utf8), kind: .text, filename: "message.txt", lifetime: .permanent, recipientID: bob.identity.id)
            let clearingWire = try alice.encrypt(clearing, to: bob.identity)
            let clearingDecoded = try bob.decrypt(clearingWire, from: alice.identity)
            XCTAssertNotNil(clearingDecoded.senderProfile)
            XCTAssertNil(clearingDecoded.senderProfile?.avatarJPEG)
            XCTAssertTrue(try bob.ingest(clearingDecoded, from: alice.identity))
            XCTAssertNil(bob.friends.first?.card.avatarJPEG)
            XCTAssertFalse(try bob.ingest(newestDecoded, from: alice.identity))
            XCTAssertNil(bob.friends.first?.card.avatarJPEG)

            let restarted = try PixelStore(directory: bobDirectory, vault: bobVault, now: { time })
            XCTAssertNil(restarted.friends.first?.card.avatarJPEG)
            XCTAssertEqual(restarted.friends.first?.card.displayName, "Alicia")
            XCTAssertEqual(restarted.friends.first?.profileUpdatedAt, clearing.senderProfile?.updatedAt)
            XCTAssertEqual(restarted.friends.first?.pinnedAt, pin)
            let senderRestarted = try PixelStore(directory: aliceDirectory, vault: aliceVault, now: { time })
            XCTAssertEqual(senderRestarted.identity.id, originalID)
            XCTAssertNil(senderRestarted.identity.avatarJPEG)
        }
    }

    func testUnknownAndTamperedProfilePacketsCannotChangePinnedContact() async throws {
        try await MainActor.run {
            let (alice, aliceDirectory, _) = try temporaryStore(now: { self.date })
            let (bob, bobDirectory, _) = try temporaryStore(now: { self.date })
            let (outsider, outsiderDirectory, _) = try temporaryStore(now: { self.date })
            defer { for directory in [aliceDirectory, bobDirectory, outsiderDirectory] { try? FileManager.default.removeItem(at: directory) } }
            try bob.addFriend(alice.identity)
            try alice.addFriend(bob.identity)
            try alice.updateDisplayName("Authenticated name")
            let originalFriends = bob.friends
            let legitimate = try alice.compose(data: Data("hello".utf8), kind: .text, filename: "message.txt", lifetime: .permanent, recipientID: bob.identity.id)
            var tampered = try alice.encrypt(legitimate, to: bob.identity)
            tampered[tampered.count - 65] ^= 1
            XCTAssertThrowsError(try bob.decrypt(tampered, from: alice.identity))
            try outsider.updateDisplayName("Pretend Alice")
            try outsider.addFriend(bob.identity)
            let forged = try outsider.compose(data: Data("hello".utf8), kind: .text, filename: "message.txt", lifetime: .permanent, recipientID: bob.identity.id)
            let outsiderWire = try outsider.encrypt(forged, to: bob.identity)
            XCTAssertThrowsError(try bob.decrypt(outsiderWire, from: alice.identity))
            XCTAssertThrowsError(try bob.ingest(forged, from: outsider.identity))
            XCTAssertEqual(bob.friends, originalFriends)
            XCTAssertTrue(bob.pixels.isEmpty)
        }
    }

    func testOwnAvatarPersistsOnlyInsideEncryptedIndexAndInvalidChangeIsAtomic() async throws {
        try await MainActor.run {
            let (store, directory, vault) = try temporaryStore(now: { self.date })
            defer { try? FileManager.default.removeItem(at: directory) }
            let photo = try avatar()
            let id = store.identity.id
            try store.updateAvatar(photo)
            let indexURL = directory.appendingPathComponent("index.enc")
            let encryptedIndex = try Data(contentsOf: indexURL)
            XCTAssertNil(encryptedIndex.range(of: photo))
            XCTAssertThrowsError(try store.updateAvatar(Data("not an avatar".utf8)))
            XCTAssertEqual(store.identity.avatarJPEG, photo)
            XCTAssertEqual(try Data(contentsOf: indexURL), encryptedIndex)
            let restored = try PixelStore(directory: directory, vault: vault, now: { self.date })
            XCTAssertEqual(restored.identity.avatarJPEG, photo)
            XCTAssertEqual(restored.identity.id, id)
        }
    }

    func testLegacyLongGraphemeNameCanReopenAndSendWithoutOversizedProfileMetadata() async throws {
        try await MainActor.run {
            let (store, directory, vault) = try temporaryStore(now: { self.date })
            let (friend, friendDirectory, _) = try temporaryStore(now: { self.date })
            defer { for directory in [directory, friendDirectory] { try? FileManager.default.removeItem(at: directory) } }
            let legacyName = "a" + String(repeating: "\u{301}", count: 300)
            XCTAssertEqual(legacyName.count, 1)
            try store.addFriend(friend.identity)
            try rewriteSnapshot(at: directory, vault: vault) { object in
                var identity = try XCTUnwrap(object["identity"] as? [String: Any])
                identity["displayName"] = legacyName
                object["identity"] = identity
                object.removeValue(forKey: "profileUpdatedAt")
            }
            let restored = try PixelStore(directory: directory, vault: vault, now: { self.date })
            XCTAssertEqual(restored.identity.displayName, legacyName)
            XCTAssertNoThrow(try restored.updateDisplayName(legacyName))
            XCTAssertThrowsError(try restored.updateDisplayName("b" + String(repeating: "\u{301}", count: 300)))
            let message = try restored.compose(data: Data("still deliverable".utf8), kind: .text, filename: "message.txt", lifetime: .permanent, recipientID: friend.identity.id)
            XCTAssertNil(message.senderProfile)
            XCTAssertNoThrow(try restored.encrypt(message, to: friend.identity))
        }
    }

    func testClockRollbackTemporarilyOmitsProfileWithoutBlockingDelivery() async throws {
        try await MainActor.run {
            var time = date
            let (store, directory, _) = try temporaryStore(now: { time })
            let (friend, friendDirectory, _) = try temporaryStore(now: { time })
            defer { for directory in [directory, friendDirectory] { try? FileManager.default.removeItem(at: directory) } }
            try store.addFriend(friend.identity)
            try store.updateDisplayName("Ari")
            time = time.addingTimeInterval(-3600)
            let duringRollback = try store.compose(data: Data("deliver".utf8), kind: .text, filename: "message.txt", lifetime: .permanent, recipientID: friend.identity.id)
            XCTAssertNil(duringRollback.senderProfile)
            XCTAssertNoThrow(try store.encrypt(duringRollback, to: friend.identity))
            time = date.addingTimeInterval(1)
            let afterCorrection = try store.compose(data: Data("profile restored".utf8), kind: .text, filename: "message.txt", lifetime: .permanent, recipientID: friend.identity.id)
            XCTAssertEqual(afterCorrection.senderProfile?.displayName, "Ari")
        }
    }

    func testLegacyReplayDigestAcceptsSameContentAfterUpgradeWithoutReapplyingProfile() async throws {
        try await MainActor.run {
            let (alice, aliceDirectory, _) = try temporaryStore(now: { self.date })
            let (bob, bobDirectory, bobVault) = try temporaryStore(now: { self.date })
            defer { for directory in [aliceDirectory, bobDirectory] { try? FileManager.default.removeItem(at: directory) } }
            try alice.addFriend(bob.identity)
            try bob.addFriend(alice.identity)
            try alice.updateDisplayName("Current Alice")
            let message = try alice.compose(data: Data("same original".utf8), kind: .text, filename: "message.txt", lifetime: .permanent, recipientID: bob.identity.id)
            let received = try bob.decrypt(alice.encrypt(message, to: bob.identity), from: alice.identity)
            XCTAssertTrue(try bob.ingest(received, from: alice.identity))
            var differentProfile = received
            differentProfile.senderProfile = PeerProfile(displayName: "Changed profile", avatarJPEG: nil, updatedAt: date.addingTimeInterval(1))
            // New entries bind the profile as well as the original content.
            XCTAssertThrowsError(try bob.ingest(differentProfile, from: alice.identity))

            var legacyPayload = received
            legacyPayload.senderProfile = nil
            let legacyDigest = Data(SHA256.hash(data: try PixelCoding.encoder.encode(legacyPayload)))
            try rewriteSnapshot(at: bobDirectory, vault: bobVault) { object in
                var entries = try XCTUnwrap(object["seen"] as? [[String: Any]])
                entries[0]["digest"] = legacyDigest.base64EncodedString()
                entries[0].removeValue(forKey: "digestVersion")
                object["seen"] = entries
                var friends = try XCTUnwrap(object["friends"] as? [[String: Any]])
                var card = try XCTUnwrap(friends[0]["card"] as? [String: Any])
                card["displayName"] = "Invitation Alice"
                friends[0]["card"] = card
                friends[0].removeValue(forKey: "profileUpdatedAt")
                object["friends"] = friends
            }
            let upgraded = try PixelStore(directory: bobDirectory, vault: bobVault, now: { self.date })
            XCTAssertFalse(try upgraded.ingest(received, from: alice.identity))
            XCTAssertEqual(upgraded.friends.first?.card.displayName, "Invitation Alice")
            XCTAssertNil(upgraded.friends.first?.profileUpdatedAt)
            XCTAssertNoThrow(try upgraded.makeReceipt(for: message.id, to: alice.identity))
            var conflict = received
            conflict.data = Data("different original".utf8)
            XCTAssertThrowsError(try upgraded.ingest(conflict, from: alice.identity))
        }
    }
}
