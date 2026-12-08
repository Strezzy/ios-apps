import XCTest
@testable import Pixli

final class PixelCryptoTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func pair(_ name: String) throws -> (PixelCrypto, PeerCard) {
        let crypto = try PixelCrypto(secrets: IdentityVault(inMemory: true).identity())
        return (crypto, crypto.card(displayName: name))
    }

    func testLifetimeWheelOrderAndMeaning() {
        XCTAssertEqual(PixelLifetime.allCases.map(\.rawValue), [1,2,3,4,5,6,7,8,9,10,0,-1])
        XCTAssertEqual(PixelLifetime.five.seconds, 5)
        XCTAssertNil(PixelLifetime.untilClosed.seconds)
        XCTAssertFalse(PixelLifetime.untilClosed.isPermanent)
        XCTAssertTrue(PixelLifetime.permanent.isPermanent)
    }

    func testInvitationRoundTripAndStableKeyIdentity() throws {
        let (_, card) = try pair("Jamie")
        let decoded = try PeerCard.parseInvitation(card.invitation)
        XCTAssertEqual(decoded, card)
        var renamed = card
        renamed.displayName = "Jamie Again"
        XCTAssertEqual(card.id, renamed.id)
        var bad = card
        bad.relayURL = "http://untrusted.example"
        bad.mailboxID = String(repeating: "a", count: 32)
        bad.dropToken = String(repeating: "b", count: 32)
        XCTAssertThrowsError(try bad.validate())
        XCTAssertThrowsError(try PeerCard.parseInvitation("pixli://friend/not-base64!"))
    }

    func testAuthenticatedBinaryRoundTripPreservesOriginalBytes() throws {
        let (alice, aliceCard) = try pair("Alice")
        let (bob, bobCard) = try pair("Bob")
        let original = Data((0..<8192).map { UInt8($0 % 256) })
        let payload = PixelPayload(createdAt: date, lifetime: .five, kind: .photo, data: original, filename: "original.heic")
        let envelope = try alice.seal(payload, to: bobCard, now: date)
        XCTAssertEqual(try PixelCrypto.senderID(in: envelope), aliceCard.id)
        let received = try bob.open(envelope, from: aliceCard, now: date)
        XCTAssertEqual(received.id, payload.id)
        XCTAssertEqual(received.data, original)
        XCTAssertEqual(received.filename, "original.heic")
        XCTAssertEqual(received.lifetime, .five)
        XCTAssertLessThan(envelope.count, original.count + 4096)
    }

    func testTamperingAndWrongIdentityAreRejected() throws {
        let (alice, aliceCard) = try pair("Alice")
        let (bob, bobCard) = try pair("Bob")
        let (mallory, malloryCard) = try pair("Mallory")
        let payload = PixelPayload(createdAt: date, lifetime: .untilClosed, kind: .text, data: Data("private".utf8), filename: "message.txt")
        let envelope = try alice.seal(payload, to: bobCard, now: date)
        var tampered = envelope
        tampered[tampered.count - 65] ^= 1
        XCTAssertThrowsError(try bob.open(tampered, from: aliceCard, now: date))
        XCTAssertThrowsError(try bob.open(envelope, from: malloryCard, now: date))
        XCTAssertThrowsError(try mallory.open(envelope, from: aliceCard, now: date))
        XCTAssertThrowsError(try bob.open(Data(envelope.prefix(20)), from: aliceCard, now: date))
    }

    func testExpiryAndInputBoundsAreEnforced() throws {
        let (alice, aliceCard) = try pair("Alice")
        let (bob, bobCard) = try pair("Bob")
        let payload = PixelPayload(createdAt: date, expiresAt: date.addingTimeInterval(60), lifetime: .one,
                                   kind: .text, data: Data("hi".utf8), filename: "message.txt")
        let envelope = try alice.seal(payload, to: bobCard, now: date)
        XCTAssertThrowsError(try bob.open(envelope, from: aliceCard, now: date.addingTimeInterval(61)))
        let badName = PixelPayload(createdAt: date, lifetime: .one, kind: .photo, data: Data([1]), filename: "../escape.jpg")
        XCTAssertThrowsError(try alice.seal(badName, to: bobCard, now: date))
        let large = PixelPayload(createdAt: date, lifetime: .one, kind: .photo,
                                 data: Data(repeating: 0, count: PixelPayload.maximumMediaBytes + 1), filename: "large.jpg")
        XCTAssertThrowsError(try alice.seal(large, to: bobCard, now: date))
        let ancient = PixelPayload(createdAt: Date(timeIntervalSince1970: -1e20), lifetime: .one,
                                   kind: .text, data: Data([1]), filename: "message.txt")
        XCTAssertThrowsError(try alice.seal(ancient, to: bobCard, now: date))
    }

    func testReceiptsAreSignedAndBoundToBothIdentities() throws {
        let (alice, aliceCard) = try pair("Alice")
        let (bob, bobCard) = try pair("Bob")
        let (other, otherCard) = try pair("Other")
        let id = UUID()
        let receipt = try bob.makeReceipt(for: id, to: aliceCard, now: date)
        XCTAssertEqual(try alice.verifyReceipt(receipt, from: bobCard, now: date), id)
        XCTAssertThrowsError(try other.verifyReceipt(receipt, from: bobCard, now: date))
        XCTAssertThrowsError(try alice.verifyReceipt(receipt, from: otherCard, now: date))
        XCTAssertThrowsError(try alice.verifyReceipt(receipt, from: bobCard, now: date.addingTimeInterval(8 * 86400)))
        var damaged = receipt
        damaged[damaged.count / 2] ^= 1
        XCTAssertThrowsError(try alice.verifyReceipt(damaged, from: bobCard, now: date))
        XCTAssertThrowsError(try alice.open(receipt, from: bobCard, now: date))
    }
}
