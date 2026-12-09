import XCTest
import CryptoKit
@testable import Pixli

final class ChatThreadsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testSelfConversationExistsWithoutFriendsOrMessages() {
        let me = card("You")
        let threads = ChatThreads.summaries(identity: me, friends: [], pixels: [])
        XCTAssertEqual(threads.count, 1)
        XCTAssertEqual(threads[0].id, "self")
        XCTAssertEqual(threads[0].title, "My chat")
        XCTAssertTrue(threads[0].isSelf)
        XCTAssertNil(threads[0].latest)
    }

    func testSelfThreadUsesOneLocalRecordAndExcludesOutgoingFriendsAndStories() {
        let me = card("You"), other = card("Ari")
        let local = pixel(sender: me.id, recipient: me.id)
        let outgoing = pixel(sender: me.id, recipient: other.id, outgoing: true, state: .queued)
        let incoming = pixel(sender: other.id, recipient: me.id)
        let story = pixel(sender: me.id, recipient: me.id, story: true)
        let rows = ChatThreads.messages(threadID: "self", identityID: me.id, pixels: [local, outgoing, incoming, story])
        XCTAssertEqual(rows.map(\.id), [local.id])
    }

    func testFriendInboxGroupsBothDirectionsAndSortsByMostRecentMessage() {
        let me = card("You"), ari = card("Ari"), sam = card("Sam")
        let friends = [Friend(card: ari, verified: true, addedAt: now), Friend(card: sam, verified: true, addedAt: now)]
        let first = pixel(sender: ari.id, recipient: me.id, offset: 0)
        let second = pixel(sender: me.id, recipient: ari.id, outgoing: true, state: .delivered, offset: 5)
        let newest = pixel(sender: sam.id, recipient: me.id, offset: 10)
        let threads = ChatThreads.summaries(identity: me, friends: friends, pixels: [first, second, newest])
        XCTAssertEqual(threads.map(\.id), ["self", sam.id, ari.id])
        XCTAssertEqual(threads.last?.count, 2)
        XCTAssertEqual(threads.last?.latest?.id, second.id)
        XCTAssertEqual(ChatThreads.messages(threadID: ari.id, identityID: me.id, pixels: [second, newest, first]).map(\.id), [first.id, second.id])
    }

    func testConsumedAndOutgoingMediaCannotOpenButPermanentSelfCanReopen() {
        let me = card("You")
        let available = pixel(sender: me.id, recipient: me.id)
        let opened = pixel(sender: me.id, recipient: me.id, state: .opened)
        let outgoing = pixel(sender: me.id, recipient: "friend", outgoing: true, state: .queued)
        let permanent = pixel(sender: me.id, recipient: me.id, lifetime: .permanent, expiry: now.addingTimeInterval(-100))
        let expired = pixel(sender: me.id, recipient: me.id, expiry: now.addingTimeInterval(-100))
        XCTAssertTrue(ChatThreads.canOpen(available, now: now))
        XCTAssertFalse(ChatThreads.canOpen(opened, now: now))
        XCTAssertFalse(ChatThreads.canOpen(outgoing, now: now))
        XCTAssertFalse(ChatThreads.canOpen(expired, now: now))
        XCTAssertTrue(ChatThreads.canOpen(permanent, now: now))
    }

    func testOutgoingStatusNeverClaimsAnIncomingOrOpenedPixel() {
        let waiting = pixel(sender: "me", recipient: "friend", outgoing: true, state: .queued)
        let delivered = pixel(sender: "me", recipient: "friend", outgoing: true, state: .delivered)
        let removed = pixel(sender: "me", recipient: "friend", outgoing: true, state: .opened)
        XCTAssertEqual(ChatThreads.stateTitle(waiting), "Waiting to deliver")
        XCTAssertEqual(ChatThreads.stateTitle(delivered), "Delivered")
        XCTAssertEqual(ChatThreads.stateTitle(removed), "Removed")
        XCTAssertTrue(ChatThreads.preview(delivered, isSelf: false).hasPrefix("You · "))
    }

    func testUnreadKindsUseNewestReceivedPixelAndExcludeViewedPermanentMedia() throws {
        let me = card("You"), ari = card("Ari")
        let friend = Friend(card: ari, verified: true, addedAt: now)
        let photo = pixel(sender: ari.id, recipient: me.id, offset: 1)
        let video = pixel(sender: ari.id, recipient: me.id, offset: 2, kind: .video)
        let text = pixel(sender: ari.id, recipient: me.id, offset: 3, kind: .text)
        let viewed = pixel(sender: ari.id, recipient: me.id, lifetime: .permanent, offset: 4, openedAt: now)
        let outgoing = pixel(sender: me.id, recipient: ari.id, outgoing: true, state: .queued, offset: 5, kind: .text)
        let story = pixel(sender: ari.id, recipient: me.id, story: true, offset: 6)
        let expired = pixel(sender: ari.id, recipient: me.id, offset: 7, expiry: now)
        let gone = pixel(sender: ari.id, recipient: me.id, state: .opened, offset: 8, kind: .text)
        let records = [photo, video, text, viewed, outgoing, story, expired, gone]
        let thread = try XCTUnwrap(ChatThreads.summaries(identity: me, friends: [friend], pixels: records, now: now).last)
        XCTAssertEqual(thread.unreadMediaCount, 2)
        XCTAssertEqual(thread.unreadTextCount, 1)
        XCTAssertEqual(thread.newestUnreadKind, .text)
        XCTAssertEqual(thread.newestPhoto?.id, photo.id)
        XCTAssertEqual(thread.latestReceivedText?.id, text.id)

        let latestMedia = pixel(sender: ari.id, recipient: me.id, offset: 9, kind: .video)
        let updated = try XCTUnwrap(ChatThreads.summaries(identity: me, friends: [friend], pixels: records + [latestMedia], now: now).last)
        XCTAssertEqual(updated.newestUnreadKind, .video)
        XCTAssertTrue(updated.hasUnreadMedia)
        XCTAssertTrue(updated.hasUnreadText)
    }

    func testExpiredAndConsumedPreviewsDisappearWithoutPurgingTheStore() throws {
        let me = card("You"), ari = card("Ari")
        let friend = Friend(card: ari, verified: true, addedAt: now)
        let photo = pixel(sender: ari.id, recipient: me.id, expiry: now.addingTimeInterval(5))
        let text = pixel(sender: ari.id, recipient: me.id, expiry: now.addingTimeInterval(5), kind: .text)
        let openedPhoto = pixel(sender: ari.id, recipient: me.id, lifetime: .permanent, offset: 1, openedAt: now)
        let later = try XCTUnwrap(ChatThreads.summaries(identity: me, friends: [friend], pixels: [photo, text, openedPhoto], now: now.addingTimeInterval(5)).last)
        XCTAssertNil(later.newestPhoto)
        XCTAssertNil(later.latestReceivedText)
        XCTAssertNil(later.newestUnreadKind)
        XCTAssertEqual(later.unreadMediaCount + later.unreadTextCount, 0)
        XCTAssertTrue(ChatThreads.canOpen(openedPhoto, now: now))

        let own = pixel(sender: me.id, recipient: me.id)
        let selfThread = ChatThreads.summaries(identity: me, friends: [], pixels: [own], now: now)[0]
        XCTAssertEqual(selfThread.newestPhoto?.id, own.id)
        XCTAssertEqual(selfThread.unreadMediaCount + selfThread.unreadTextCount, 0)
    }

    func testPinnedFriendsLeadMyChatAndSortingHasStableIdentityTieBreak() {
        let me = card("You"), first = card("Ari"), second = card("ari"), recent = card("Sam")
        let firstPin = Friend(card: first, verified: true, addedAt: now, pinnedAt: now)
        let secondPin = Friend(card: second, verified: true, addedAt: now, pinnedAt: now)
        let ordinary = Friend(card: recent, verified: true, addedAt: now)
        let newest = pixel(sender: recent.id, recipient: me.id, offset: 50)
        let expected = [first.id, second.id].sorted() + ["self", recent.id]
        let a = ChatThreads.summaries(identity: me, friends: [ordinary, firstPin, secondPin], pixels: [newest], now: now)
        let b = ChatThreads.summaries(identity: me, friends: [secondPin, ordinary, firstPin], pixels: [newest], now: now)
        XCTAssertEqual(a.map(\.id), expected)
        XCTAssertEqual(b.map(\.id), expected)
        XCTAssertEqual(ChatThreads.summaries(identity: me, friends: [firstPin, ordinary], pixels: [], query: "Nobody", now: now).map(\.id), ["self"])
    }

    private func card(_ name: String) -> PeerCard {
        PeerCard(displayName: name, agreementPublicKey: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation,
                 signingPublicKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)
    }
    private func pixel(sender: String, recipient: String, outgoing: Bool = false, state: PixelState = .available,
                       lifetime: PixelLifetime = .untilClosed, story: Bool = false, offset: TimeInterval = 0, expiry: Date? = nil,
                       kind: PixelKind = .photo, openedAt: Date? = nil) -> StoredPixel {
        StoredPixel(id: UUID(), senderID: sender, senderName: "Person", recipientID: recipient, outgoing: outgoing,
                    kind: kind, lifetime: lifetime, createdAt: now.addingTimeInterval(offset),
                    expiresAt: expiry ?? now.addingTimeInterval(1000), filename: "Pixel.jpg", isStory: story,
                    state: state, openedAt: openedAt ?? (state == .opened ? now : nil))
    }
}
