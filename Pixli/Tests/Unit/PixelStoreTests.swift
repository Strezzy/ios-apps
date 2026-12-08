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
}
