import XCTest
@testable import Pixli

final class PixelStoreTests: XCTestCase {
    @MainActor
    private func temporaryStore(vault: IdentityVault = IdentityVault(inMemory: true), now: @escaping () -> Date = Date.init) throws -> (PixelStore, URL, IdentityVault) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Pixli-tests-\(UUID().uuidString)", isDirectory: true)
        return (try PixelStore(directory: directory, vault: vault, now: now), directory, vault)
    }

    func testOneTimeViewDestroysKeyAndCannotReopen() async throws {
        try await MainActor.run {
            let (store, directory, vault) = try temporaryStore()
            defer { try? FileManager.default.removeItem(at: directory) }
            let payload = try store.saveForSelf(data: Data("private original".utf8), kind: .text, filename: "message.txt", lifetime: .five)
            XCTAssertTrue(try vault.hasPixelKey(payload.id))
            XCTAssertEqual(try store.beginViewing(payload.id).data, payload.data)
            XCTAssertEqual(store.pixels.first?.state, .viewing)
            XCTAssertThrowsError(try store.beginViewing(payload.id))
            try store.finishViewing(payload.id)
            XCTAssertEqual(store.pixels.first?.state, .opened)
            XCTAssertFalse(try vault.hasPixelKey(payload.id))
            XCTAssertThrowsError(try store.load(payload.id))
            let reopened = try PixelStore(directory: directory, vault: vault)
            XCTAssertEqual(reopened.identity.id, store.identity.id)
            XCTAssertThrowsError(try reopened.beginViewing(payload.id))
        }
    }

    func testInterruptedViewFailsClosedAfterRestart() async throws {
        try await MainActor.run {
            let (store, directory, vault) = try temporaryStore()
            defer { try? FileManager.default.removeItem(at: directory) }
            let pixel = try store.saveForSelf(data: Data([1,2,3]), kind: .photo, filename: "photo.jpg", lifetime: .untilClosed)
            _ = try store.beginViewing(pixel.id)
            let restarted = try PixelStore(directory: directory, vault: vault)
            XCTAssertEqual(restarted.pixels.first?.state, .opened)
            XCTAssertFalse(try vault.hasPixelKey(pixel.id))
            XCTAssertThrowsError(try restarted.load(pixel.id))
        }
    }

    func testPermanentSurvivesTransitExpiryButStoryExpires() async throws {
        try await MainActor.run {
            var time = Date(timeIntervalSince1970: 1_800_000_000)
            let (store, directory, vault) = try temporaryStore(now: { time })
            defer { try? FileManager.default.removeItem(at: directory) }
            let permanent = try store.saveForSelf(data: Data([1]), kind: .photo, filename: "keep.jpg", lifetime: .permanent)
            let story = try store.saveForSelf(data: Data([2]), kind: .photo, filename: "story.jpg", lifetime: .five, isStory: true)
            XCTAssertTrue(story.lifetime.isPermanent)
            _ = try store.beginViewing(permanent.id)
            try store.finishViewing(permanent.id)
            XCTAssertEqual(try store.load(permanent.id).data, Data([1]))
            _ = try store.beginViewing(story.id)
            try store.finishViewing(story.id)
            XCTAssertEqual(try store.load(story.id).data, Data([2]))
            time = time.addingTimeInterval(8 * 86400)
            try store.purgeExpired()
            XCTAssertEqual(try store.beginViewing(permanent.id).data, Data([1]))
            XCTAssertThrowsError(try store.load(story.id))
            XCTAssertFalse(try vault.hasPixelKey(story.id))
            XCTAssertTrue(try vault.hasPixelKey(permanent.id))
        }
    }

    func testOriginalDeletedOnlyAfterAuthenticatedRecipientReceipt() async throws {
        try await MainActor.run {
            let (alice, aliceDirectory, aliceVault) = try temporaryStore()
            let (bob, bobDirectory, _) = try temporaryStore()
            let (other, otherDirectory, _) = try temporaryStore()
            defer {
                for directory in [aliceDirectory, bobDirectory, otherDirectory] { try? FileManager.default.removeItem(at: directory) }
            }
            try alice.addFriend(bob.identity)
            try alice.addFriend(other.identity)
            try bob.addFriend(alice.identity)
            let pixel = try alice.compose(data: Data("hello".utf8), kind: .text, filename: "message.txt", lifetime: .three, recipientID: bob.identity.id)
            let wire = try alice.encrypt(pixel, to: bob.identity)
            XCTAssertEqual(wire, try alice.encrypt(pixel, to: bob.identity))
            let decoded = try bob.decrypt(wire, from: alice.identity)
            XCTAssertTrue(try bob.ingest(decoded, from: alice.identity))
            XCTAssertFalse(try bob.ingest(decoded, from: alice.identity))
            var conflicting = decoded
            conflicting.data = Data("changed".utf8)
            XCTAssertThrowsError(try bob.ingest(conflicting, from: alice.identity))
            XCTAssertTrue(try aliceVault.hasPixelKey(pixel.id))
            let receipt = try bob.makeReceipt(for: pixel.id, to: alice.identity)
            XCTAssertThrowsError(try alice.applyReceipt(receipt, from: other.identity))
            XCTAssertTrue(try aliceVault.hasPixelKey(pixel.id))
            XCTAssertEqual(try alice.applyReceipt(receipt, from: bob.identity), pixel.id)
            XCTAssertEqual(try alice.applyReceipt(receipt, from: bob.identity), pixel.id)
            XCTAssertEqual(alice.pixels.first?.state, .delivered)
            XCTAssertFalse(try aliceVault.hasPixelKey(pixel.id))
            _ = try bob.beginViewing(pixel.id)
            try bob.finishViewing(pixel.id)
            XCTAssertFalse(try bob.ingest(decoded, from: alice.identity))
            XCTAssertThrowsError(try bob.load(pixel.id))
        }
    }

    func testUnknownSenderAndUnpersistedReceiptAreRejected() async throws {
        try await MainActor.run {
            let (alice, aliceDirectory, _) = try temporaryStore()
            let (bob, bobDirectory, _) = try temporaryStore()
            defer { for directory in [aliceDirectory, bobDirectory] { try? FileManager.default.removeItem(at: directory) } }
            let payload = PixelPayload(lifetime: .one, kind: .text, data: Data("hi".utf8), filename: "message.txt")
            XCTAssertThrowsError(try bob.ingest(payload, from: alice.identity))
            try bob.addFriend(alice.identity)
            XCTAssertThrowsError(try bob.makeReceipt(for: payload.id, to: alice.identity))
        }
    }

    func testDiskContainsEncryptedMetadataAndMedia() async throws {
        try await MainActor.run {
            let (store, directory, _) = try temporaryStore()
            defer { try? FileManager.default.removeItem(at: directory) }
            try store.updateDisplayName("PRIVATE-IDENTITY-TEST")
            let text = "PRIVATE-ORIGINAL-PAYLOAD-TEST"
            let pixel = try store.saveForSelf(data: Data(text.utf8), kind: .text, filename: "message.txt", lifetime: .permanent)
            let index = try Data(contentsOf: directory.appendingPathComponent("index.enc"))
            let media = try Data(contentsOf: directory.appendingPathComponent("Pixels/\(pixel.id.uuidString.lowercased()).enc"))
            XCTAssertNil(index.range(of: Data("PRIVATE-IDENTITY-TEST".utf8)))
            XCTAssertNil(media.range(of: Data(text.utf8)))
            XCTAssertEqual(try store.load(pixel.id).text, text)
        }
    }

    func testPermanentReadMarkerPersistsWhileOriginalRemainsReusable() async throws {
        try await MainActor.run {
            var time = Date(timeIntervalSince1970: 1_800_000_000)
            let (store, directory, vault) = try temporaryStore(now: { time })
            defer { try? FileManager.default.removeItem(at: directory) }
            let payload = try store.saveForSelf(data: Data("keep this".utf8), kind: .text, filename: "message.txt", lifetime: .permanent)
            XCTAssertTrue(try XCTUnwrap(store.pixels.first).isUnreadInChat(at: time))
            _ = try store.previewPayload(payload.id)
            XCTAssertNil(store.pixels.first?.openedAt)
            _ = try store.beginViewing(payload.id)
            let firstOpened = try XCTUnwrap(store.pixels.first?.openedAt)
            XCTAssertEqual(store.pixels.first?.state, .available)
            XCTAssertFalse(try XCTUnwrap(store.pixels.first).isUnreadInChat(at: time))
            time = time.addingTimeInterval(10)
            let reopened = try PixelStore(directory: directory, vault: vault, now: { time })
            XCTAssertEqual(reopened.pixels.first?.openedAt, firstOpened)
            XCTAssertEqual(try reopened.beginViewing(payload.id).data, payload.data)
            XCTAssertEqual(reopened.pixels.first?.openedAt, firstOpened)
            XCTAssertTrue(try vault.hasPixelKey(payload.id))
            let photo = try reopened.saveForSelf(data: Data([1]), kind: .photo, filename: "saved.jpg", lifetime: .permanent)
            _ = try reopened.previewPayload(photo.id)
            _ = try reopened.beginViewing(photo.id)
            XCTAssertThrowsError(try reopened.previewPayload(photo.id))
            XCTAssertEqual(try reopened.load(photo.id).data, photo.data)
        }
    }

    func testInboxPreviewDoesNotConsumeContentChangeIndexOrCreatePlaintextFiles() async throws {
        try await MainActor.run {
            let (store, directory, vault) = try temporaryStore()
            defer { try? FileManager.default.removeItem(at: directory) }
            let payload = try store.saveForSelf(data: Data("VOLATILE-PREVIEW-ONLY".utf8), kind: .text, filename: "message.txt", lifetime: .one)
            let indexURL = directory.appendingPathComponent("index.enc")
            let indexBefore = try Data(contentsOf: indexURL)
            let pathsBefore = try FileManager.default.subpathsOfDirectory(atPath: directory.path).sorted()
            XCTAssertEqual(try store.previewPayload(payload.id).text, "VOLATILE-PREVIEW-ONLY")
            XCTAssertEqual(store.pixels.first?.state, .available)
            XCTAssertNil(store.pixels.first?.openedAt)
            XCTAssertTrue(try vault.hasPixelKey(payload.id))
            XCTAssertEqual(try Data(contentsOf: indexURL), indexBefore)
            XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: directory.path).sorted(), pathsBefore)
            _ = try store.beginViewing(payload.id)
            XCTAssertThrowsError(try store.previewPayload(payload.id))
            try store.finishViewing(payload.id)
            XCTAssertThrowsError(try store.previewPayload(payload.id))
        }
    }

    func testInboxPreviewRejectsExpiredOutgoingStoryAndVideoRecords() async throws {
        try await MainActor.run {
            var time = Date(timeIntervalSince1970: 1_800_000_000)
            let (store, directory, _) = try temporaryStore(now: { time })
            let (other, otherDirectory, _) = try temporaryStore(now: { time })
            defer { for directory in [directory, otherDirectory] { try? FileManager.default.removeItem(at: directory) } }
            try store.addFriend(other.identity)
            let outgoing = try store.compose(data: Data([1]), kind: .photo, filename: "photo.jpg", lifetime: .five, recipientID: other.identity.id)
            let story = try store.saveForSelf(data: Data([2]), kind: .photo, filename: "story.jpg", lifetime: .permanent, isStory: true)
            let video = try store.saveForSelf(data: Data([3]), kind: .video, filename: "video.mov", lifetime: .one)
            let photo = try store.saveForSelf(data: Data([4]), kind: .photo, filename: "photo.jpg", lifetime: .one)
            for id in [outgoing.id, story.id, video.id] { XCTAssertThrowsError(try store.previewPayload(id)) }
            XCTAssertEqual(try store.previewPayload(photo.id).data, photo.data)
            time = photo.expiresAt
            XCTAssertThrowsError(try store.previewPayload(photo.id))
            XCTAssertNil(store.pixels.first { $0.id == photo.id }?.openedAt)
        }
    }

    func testPinPreferencesSurviveRestartAndInvitationRefreshThenUnpin() async throws {
        try await MainActor.run {
            let time = Date(timeIntervalSince1970: 1_800_000_000)
            let (store, directory, vault) = try temporaryStore(now: { time })
            let (other, otherDirectory, _) = try temporaryStore(now: { time })
            defer { for directory in [directory, otherDirectory] { try? FileManager.default.removeItem(at: directory) } }
            try store.addFriend(other.identity)
            try store.setPinned(true, friendID: other.identity.id)
            let pinnedAt = try XCTUnwrap(store.friends.first?.pinnedAt)
            try store.setPinned(true, friendID: other.identity.id)
            try store.addFriend(other.identity)
            let restarted = try PixelStore(directory: directory, vault: vault, now: { time })
            XCTAssertEqual(restarted.friends.first?.pinnedAt, pinnedAt)
            XCTAssertTrue(try XCTUnwrap(restarted.friends.first).isPinned)
            XCTAssertThrowsError(try restarted.setPinned(true, friendID: "not-a-friend"))
            try restarted.setPinned(false, friendID: other.identity.id)
            let unpinned = try PixelStore(directory: directory, vault: vault, now: { time })
            XCTAssertFalse(try XCTUnwrap(unpinned.friends.first).isPinned)
            XCTAssertNil(unpinned.friends.first?.pinnedAt)
        }
    }
}
