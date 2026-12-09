import XCTest
@testable import Pixli

final class StorySequenceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func post(_ number: Int, author: String = "alice", created: TimeInterval = -100,
                      expires: TimeInterval = 1000, outgoing: Bool = false,
                      isStory: Bool = true, state: PixelState = .available,
                      kind: PixelKind = .photo) -> StoredPixel {
        StoredPixel(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!,
                    senderID: author, senderName: author.capitalized, recipientID: "viewer", outgoing: outgoing,
                    kind: kind, lifetime: .permanent, createdAt: now.addingTimeInterval(created),
                    expiresAt: now.addingTimeInterval(expires), filename: "post.jpg", isStory: isStory, state: state)
    }

    func testOneGroupPerAuthorAndOldestFirstPosts() {
        let aliceEarly = post(1, created: -300)
        let aliceLate = post(2, created: -50)
        let bob = post(3, author: "bob", created: -100)
        let groups = StoryGrouping.groups(from: [aliceLate, bob, aliceEarly], now: now)
        XCTAssertEqual(groups.map(\.authorID), ["alice", "bob"])
        XCTAssertEqual(groups[0].posts.map(\.id), [aliceEarly.id, aliceLate.id])
        XCTAssertEqual(groups[0].cover.id, aliceLate.id)
        XCTAssertEqual(groups[1].posts.count, 1)
    }

    func testGroupingExcludesExpiredOutgoingDeletedAndNonStoryContent() {
        let valid = post(1)
        let groups = StoryGrouping.groups(from: [
            valid, post(2, expires: 0), post(3, expires: -1), post(4, outgoing: true),
            post(5, isStory: false), post(6, state: .opened), post(7, state: .delivered)
        ], now: now)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].posts.map(\.id), [valid.id])
        XCTAssertTrue(StoryGrouping.groups(from: [post(2, expires: 0)], now: now).isEmpty)
    }

    func testTimestampTiesHaveDeterministicOrder() {
        let first = post(1)
        let second = post(2)
        let other = post(3, author: "bob")
        let groups = StoryGrouping.groups(from: [second, other, first], now: now)
        XCTAssertEqual(groups.map(\.authorID), ["alice", "bob"])
        XCTAssertEqual(groups[0].posts.map(\.id), [first.id, second.id])
    }

    func testSequenceAdvancesChronologicallyAndClosesAfterLastWithoutLooping() {
        let a = post(1, created: -300)
        let b = post(2, created: -200)
        let c = post(3, created: -100)
        var sequence = StorySequence(authorID: "alice", pixels: [c, a, b, post(4, author: "bob")], now: now)
        XCTAssertEqual(sequence.current?.id, a.id)
        XCTAssertTrue(sequence.advance(now: now))
        XCTAssertEqual(sequence.current?.id, b.id)
        XCTAssertTrue(sequence.advance(now: now))
        XCTAssertEqual(sequence.current?.id, c.id)
        XCTAssertFalse(sequence.advance(now: now))
        XCTAssertTrue(sequence.isFinished)
        XCTAssertNil(sequence.current)
        XCTAssertFalse(sequence.advance(now: now))
    }

    func testPreviousRestartsFirstAndNavigationSkipsExpiredOrDeletedPosts() {
        let a = post(1, created: -300, expires: 1000)
        let b = post(2, created: -200, expires: 1)
        let c = post(3, created: -100, expires: 1000)
        var sequence = StorySequence(authorID: "alice", pixels: [c, b, a], now: now)
        XCTAssertTrue(sequence.previous(now: now))
        XCTAssertEqual(sequence.current?.id, a.id)
        XCTAssertTrue(sequence.advance(now: now.addingTimeInterval(2)))
        XCTAssertEqual(sequence.current?.id, c.id)
        XCTAssertTrue(sequence.previous(now: now.addingTimeInterval(2)))
        XCTAssertEqual(sequence.current?.id, a.id)
        XCTAssertTrue(sequence.advance(now: now, availableIDs: [a.id, c.id]))
        XCTAssertEqual(sequence.current?.id, c.id)
        XCTAssertFalse(sequence.previous(now: now, availableIDs: []))
        XCTAssertTrue(sequence.isFinished)
    }

    func testPhotoAndVideoTimingRulesAndHardExpiryProgress() {
        XCTAssertEqual(StoryPlaybackRules.duration(kind: .photo, lifetime: .three), 3)
        XCTAssertEqual(StoryPlaybackRules.duration(kind: .photo, lifetime: .untilClosed), 5)
        XCTAssertEqual(StoryPlaybackRules.duration(kind: .photo, lifetime: .permanent), 5)
        XCTAssertEqual(StoryPlaybackRules.duration(kind: .video, lifetime: .permanent, videoDuration: 7.25), 7.25)
        XCTAssertEqual(StoryPlaybackRules.duration(kind: .video, lifetime: .one, videoDuration: 90), 20)
        XCTAssertEqual(StoryPlaybackRules.duration(kind: .video, lifetime: .permanent, videoDuration: .nan), 20)
        XCTAssertEqual(StoryPlaybackRules.duration(kind: .video, lifetime: .permanent, videoDuration: -1), 20)
        let end = StoryPlaybackRules.deadline(startedAt: now, duration: 5, expiresAt: now.addingTimeInterval(2))
        XCTAssertEqual(end, now.addingTimeInterval(2))
        XCTAssertEqual(StoryPlaybackRules.progress(at: now, startedAt: nil, deadline: nil), 0)
        XCTAssertEqual(StoryPlaybackRules.progress(at: now.addingTimeInterval(1), startedAt: now, deadline: end), 0.5)
        XCTAssertEqual(StoryPlaybackRules.progress(at: now.addingTimeInterval(4), startedAt: now, deadline: end), 1)
        XCTAssertEqual(StoryPlaybackRules.progress(at: now.addingTimeInterval(-1), startedAt: now, deadline: end), 0)
    }

    func testLargeSequenceProgressWindowRemainsBounded() {
        let posts = (1...47).map { post($0, created: TimeInterval($0 - 100)) }
        var sequence = StorySequence(authorID: "alice", pixels: Array(posts.reversed()), now: now)
        XCTAssertEqual(sequence.segmentRange(), 0..<20)
        for _ in 0..<23 { XCTAssertTrue(sequence.advance(now: now)) }
        XCTAssertEqual(sequence.segmentRange(), 20..<40)
        for _ in 23..<46 { XCTAssertTrue(sequence.advance(now: now)) }
        XCTAssertEqual(sequence.segmentRange(), 40..<47)
        XCTAssertEqual(sequence.current?.id, posts.last?.id)
    }

    func testStoryStoreRemainsRepeatableAndExpiresAtTwentyFourHours() async throws {
        try await MainActor.run {
            var clock = now
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Pixli-story-tests-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let vault = IdentityVault(inMemory: true)
            let store = try PixelStore(directory: directory, vault: vault, now: { clock })
            let story = try store.saveForSelf(data: Data([1, 2, 3]), kind: .photo, filename: "story.jpg", lifetime: .five, isStory: true)
            for _ in 0..<2 {
                XCTAssertEqual(try store.beginViewing(story.id).data, story.data)
                try store.finishViewing(story.id)
            }
            XCTAssertEqual(store.pixels.first?.state, .available)
            XCTAssertEqual(StoryGrouping.groups(from: store.pixels, now: clock).count, 1)
            clock = story.expiresAt
            XCTAssertTrue(StoryGrouping.groups(from: store.pixels, now: clock).isEmpty)
            XCTAssertThrowsError(try store.beginViewing(story.id))
            try store.purgeExpired()
            XCTAssertFalse(try vault.hasPixelKey(story.id))
            XCTAssertThrowsError(try store.load(story.id))
        }
    }

    func testDeletingSelectedStoryRemovesOnlyThatLocalPostAndAdvancesOnce() async throws {
        try await MainActor.run {
            var clock = now
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Pixli-story-delete-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let vault = IdentityVault(inMemory: true)
            let store = try PixelStore(directory: directory, vault: vault, now: { clock })
            let first = try store.saveForSelf(data: Data([1]), kind: .photo, filename: "first.jpg", lifetime: .permanent, isStory: true)
            clock = clock.addingTimeInterval(1)
            let second = try store.saveForSelf(data: Data([2]), kind: .photo, filename: "second.jpg", lifetime: .permanent, isStory: true)
            clock = clock.addingTimeInterval(1)
            let third = try store.saveForSelf(data: Data([3]), kind: .photo, filename: "third.jpg", lifetime: .permanent, isStory: true)
            var sequence = StorySequence(authorID: store.identity.id, pixels: store.pixels, now: clock)
            let selectedID = try XCTUnwrap(sequence.current?.id)
            XCTAssertEqual(selectedID, first.id)
            _ = try store.beginViewing(selectedID)
            try store.finishViewing(selectedID)
            try store.delete(selectedID)

            let remaining = StoryGrouping.posts(for: store.identity.id, in: store.pixels, now: clock)
            XCTAssertEqual(remaining.map(\.id), [second.id, third.id])
            XCTAssertFalse(try vault.hasPixelKey(selectedID))
            XCTAssertThrowsError(try store.load(selectedID))
            XCTAssertEqual(try store.load(second.id).data, Data([2]))
            XCTAssertEqual(try store.load(third.id).data, Data([3]))
            let available = Set(remaining.map(\.id))
            XCTAssertTrue(sequence.advance(now: clock, availableIDs: available))
            XCTAssertEqual(sequence.current?.id, second.id)
            XCTAssertTrue(sequence.previous(now: clock, availableIDs: available))
            XCTAssertEqual(sequence.current?.id, second.id)
        }
    }
}
