import Foundation
import CryptoKit

/// Protocol v1 is a small authenticated envelope, not an audited messaging protocol.
/// It does not provide a Double Ratchet or post-compromise security.
final class PixelCrypto {
    static let maximumEnvelopeBytes = 32 * 1024 * 1024
    private static let magic = Data("PXLI1".utf8)
    private static let signatureDomain = Data("Pixli.message.signature.v1\0".utf8)
    private static let keyDomain = Data("Pixli.message.key.v1\0".utf8)
    private static let receiptDomain = Data("Pixli.delivery.receipt.v1\0".utf8)

    private let agreement: Curve25519.KeyAgreement.PrivateKey
    private let signing: Curve25519.Signing.PrivateKey

    init(secrets: IdentityVault.Secrets) throws {
        agreement = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: secrets.agreement)
        signing = try Curve25519.Signing.PrivateKey(rawRepresentation: secrets.signing)
    }
    func card(displayName: String) -> PeerCard {
        PeerCard(displayName: displayName,
                 agreementPublicKey: agreement.publicKey.rawRepresentation,
                 signingPublicKey: signing.publicKey.rawRepresentation)
    }
    private var identityID: String { card(displayName: "You").id }

    private struct Header: Codable {
        let version: Int
        let senderID: String
        let recipientID: String
        let messageID: UUID
        let createdMilliseconds: Int64
        let expiresMilliseconds: Int64
        let ephemeralKey: Data
        let salt: Data
    }
    private struct PayloadMetadata: Codable {
        let id: UUID
        let createdAt: Date
        let expiresAt: Date
        let lifetime: PixelLifetime
        let kind: PixelKind
        let filename: String
        let isStory: Bool
        let senderProfile: PeerProfile?
    }
    private struct ReceiptBody: Codable {
        let version: Int
        let purpose: String
        let messageID: UUID
        let senderID: String
        let recipientID: String
        let createdMilliseconds: Int64
        let expiresMilliseconds: Int64
    }
    private struct Receipt: Codable {
        let body: ReceiptBody
        let signature: Data
    }

    func seal(_ payload: PixelPayload, to recipient: PeerCard, now: Date = Date()) throws -> Data {
        try payload.validate(now: now)
        try recipient.validate()
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let salt = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let header = Header(version: 1, senderID: identityID, recipientID: recipient.id,
                            messageID: payload.id,
                            createdMilliseconds: Self.milliseconds(payload.createdAt),
                            expiresMilliseconds: Self.milliseconds(payload.expiresAt),
                            ephemeralKey: ephemeral.publicKey.rawRepresentation, salt: salt)
        let headerBytes = try PixelCoding.encoder.encode(header)
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: recipient.agreementPublicKey))
        let key = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                                                sharedInfo: Self.keyDomain + headerBytes, outputByteCount: 32)
        let metadata = PayloadMetadata(id: payload.id, createdAt: payload.createdAt, expiresAt: payload.expiresAt,
                                       lifetime: payload.lifetime, kind: payload.kind, filename: payload.filename,
                                       isStory: payload.isStory, senderProfile: payload.senderProfile)
        let metadataBytes = try PixelCoding.encoder.encode(metadata)
        guard metadataBytes.count <= 4096 else { throw PixliError.tooLarge }
        let plaintext = Self.lengthPrefix(metadataBytes.count) + metadataBytes + payload.data
        let box = try AES.GCM.seal(plaintext, using: key, authenticating: headerBytes)
        guard let encrypted = box.combined else { throw PixliError.invalidMessage }
        let unsigned = Self.magic + Self.lengthPrefix(headerBytes.count) + headerBytes + encrypted
        let signature = try signing.signature(for: Self.signatureDomain + unsigned)
        let result = unsigned + signature
        guard result.count <= Self.maximumEnvelopeBytes else { throw PixliError.tooLarge }
        return result
    }

    func open(_ data: Data, from sender: PeerCard, now: Date = Date()) throws -> PixelPayload {
        try sender.validate()
        let parsed = try Self.parse(data)
        let header = parsed.header
        guard header.version == 1 else { throw PixliError.unsupportedVersion }
        guard header.recipientID == identityID else { throw PixliError.wrongRecipient }
        guard header.senderID == sender.id else { throw PixliError.invalidSignature }
        try Self.validateTimes(created: header.createdMilliseconds, expires: header.expiresMilliseconds, now: now)
        guard header.ephemeralKey.count == 32, header.salt.count == 32 else { throw PixliError.invalidMessage }
        let signingKey = try Curve25519.Signing.PublicKey(rawRepresentation: sender.signingPublicKey)
        guard signingKey.isValidSignature(parsed.signature, for: Self.signatureDomain + parsed.unsigned) else { throw PixliError.invalidSignature }
        let shared = try agreement.sharedSecretFromKeyAgreement(with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: header.ephemeralKey))
        let key = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: header.salt,
                                                sharedInfo: Self.keyDomain + parsed.headerBytes, outputByteCount: 32)
        let box = try AES.GCM.SealedBox(combined: parsed.encrypted)
        let plaintext = try AES.GCM.open(box, using: key, authenticating: parsed.headerBytes)
        guard plaintext.count >= 5 else { throw PixliError.invalidMessage }
        let metadataLength = Self.readLength(plaintext.prefix(4))
        guard metadataLength > 0, metadataLength <= 4096, plaintext.count > 4 + metadataLength else { throw PixliError.invalidMessage }
        let metadata = try PixelCoding.decoder.decode(PayloadMetadata.self, from: plaintext.subdata(in: 4..<(4 + metadataLength)))
        let payload = PixelPayload(id: metadata.id, createdAt: metadata.createdAt, expiresAt: metadata.expiresAt,
                                   lifetime: metadata.lifetime, kind: metadata.kind,
                                   data: plaintext.subdata(in: (4 + metadataLength)..<plaintext.count),
                                   filename: metadata.filename, isStory: metadata.isStory, senderProfile: metadata.senderProfile)
        guard payload.id == header.messageID,
              abs(payload.createdAt.timeIntervalSince1970 * 1000 - Double(header.createdMilliseconds)) < 2,
              abs(payload.expiresAt.timeIntervalSince1970 * 1000 - Double(header.expiresMilliseconds)) < 2,
              metadata.lifetime == payload.lifetime else { throw PixliError.invalidMessage }
        try payload.validate(now: now)
        return payload
    }

    /// Verifies a persisted outbox packet without access to the recipient's private key.
    func validateOutbound(_ data: Data, to recipient: PeerCard, now: Date = Date()) throws -> UUID {
        let parsed = try Self.parse(data)
        guard parsed.header.version == 1, parsed.header.senderID == identityID,
              parsed.header.recipientID == recipient.id else { throw PixliError.invalidMessage }
        try Self.validateTimes(created: parsed.header.createdMilliseconds, expires: parsed.header.expiresMilliseconds, now: now)
        guard signing.publicKey.isValidSignature(parsed.signature, for: Self.signatureDomain + parsed.unsigned) else { throw PixliError.invalidSignature }
        return parsed.header.messageID
    }

    /// This routing hint is untrusted until `open` or `verifyReceipt` succeeds.
    static func senderID(in data: Data) throws -> String {
        guard data.count <= maximumEnvelopeBytes else { throw PixliError.tooLarge }
        let id: String
        if data.starts(with: magic) { id = try parse(data).header.senderID }
        else {
            guard data.count <= 4096 else { throw PixliError.invalidReceipt }
            id = try PixelCoding.decoder.decode(Receipt.self, from: data).body.senderID
        }
        guard id.count == 64, id.allSatisfy({ "0123456789abcdef".contains($0) }) else { throw PixliError.invalidMessage }
        return id
    }
    static func messageID(in data: Data) throws -> UUID { try parse(data).header.messageID }

    func makeReceipt(for messageID: UUID, to recipient: PeerCard, now: Date = Date()) throws -> Data {
        try recipient.validate()
        let body = ReceiptBody(version: 1, purpose: "persisted", messageID: messageID,
                               senderID: identityID, recipientID: recipient.id,
                               createdMilliseconds: Self.milliseconds(now),
                               expiresMilliseconds: Self.milliseconds(now.addingTimeInterval(PixelPayload.maximumTransitAge)))
        let signature = try signing.signature(for: Self.receiptDomain + PixelCoding.encoder.encode(body))
        return try PixelCoding.encoder.encode(Receipt(body: body, signature: signature))
    }
    func verifyReceipt(_ data: Data, from sender: PeerCard, now: Date = Date()) throws -> UUID {
        guard data.count <= 4096 else { throw PixliError.invalidReceipt }
        try sender.validate()
        let receipt = try PixelCoding.decoder.decode(Receipt.self, from: data)
        guard receipt.body.version == 1, receipt.body.purpose == "persisted",
              receipt.body.senderID == sender.id, receipt.body.recipientID == identityID,
              receipt.signature.count == 64 else { throw PixliError.invalidReceipt }
        try Self.validateTimes(created: receipt.body.createdMilliseconds, expires: receipt.body.expiresMilliseconds, now: now)
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: sender.signingPublicKey)
        let signedBody = try PixelCoding.encoder.encode(receipt.body)
        guard key.isValidSignature(receipt.signature, for: Self.receiptDomain + signedBody) else { throw PixliError.invalidSignature }
        return receipt.body.messageID
    }

    private static func parse(_ data: Data) throws -> (header: Header, headerBytes: Data, encrypted: Data, signature: Data, unsigned: Data) {
        guard data.count <= maximumEnvelopeBytes, data.count > 5 + 4 + 64 + 28,
              data.starts(with: magic) else { throw PixliError.invalidMessage }
        let headerLength = readLength(data.subdata(in: 5..<9))
        guard headerLength > 0, headerLength <= 4096,
              data.count >= 9 + headerLength + 64 + 28 else { throw PixliError.invalidMessage }
        let headerBytes = data.subdata(in: 9..<(9 + headerLength))
        let header = try PixelCoding.decoder.decode(Header.self, from: headerBytes)
        // Only our canonical representation is accepted, preventing signature ambiguities.
        guard try PixelCoding.encoder.encode(header) == headerBytes else { throw PixliError.invalidMessage }
        return (header, headerBytes,
                data.subdata(in: (9 + headerLength)..<(data.count - 64)),
                Data(data.suffix(64)), Data(data.dropLast(64)))
    }
    private static func validateTimes(created: Int64, expires: Int64, now: Date) throws {
        let current = now.timeIntervalSince1970 * 1000
        guard Double(created) >= 0, Double(created) <= current + 300_000,
              Double(expires) > Double(created),
              Double(expires) - Double(created) <= PixelPayload.maximumTransitAge * 1000 + 1 else { throw PixliError.invalidMessage }
        guard Double(expires) > current else { throw PixliError.expired }
    }
    private static func milliseconds(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded(.down)) }
    private static func lengthPrefix(_ value: Int) -> Data {
        let number = UInt32(value)
        return Data([UInt8((number >> 24) & 255), UInt8((number >> 16) & 255), UInt8((number >> 8) & 255), UInt8(number & 255)])
    }
    private static func readLength(_ data: Data) -> Int { data.reduce(0) { ($0 << 8) | Int($1) } }
}
