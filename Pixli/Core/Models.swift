import Foundation
import CryptoKit

enum PixelLifetime: Int, Codable, CaseIterable, Identifiable, Sendable {
    case one = 1, two, three, four, five, six, seven, eight, nine, ten
    case untilClosed = 0
    case permanent = -1

    static let allCases: [PixelLifetime] = [.one, .two, .three, .four, .five, .six, .seven, .eight, .nine, .ten, .untilClosed, .permanent]
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .untilClosed: return "∞"
        case .permanent: return "Keep"
        default: return "\(rawValue)s"
        }
    }
    var accessibilityTitle: String {
        switch self {
        case .untilClosed: return "Until closed"
        case .permanent: return "Permanent"
        default: return "\(rawValue) seconds"
        }
    }
    var seconds: TimeInterval? { rawValue > 0 ? TimeInterval(rawValue) : nil }
    var isPermanent: Bool { self == .permanent }
}

enum PixelKind: String, Codable, Sendable { case photo, video, text }
enum PixelState: String, Codable, Sendable { case available, viewing, opened, queued, delivered }

enum PixliError: LocalizedError {
    case invalidInvitation, invalidMessage, tooLarge, expired, invalidSignature, wrongRecipient
    case unknownFriend, duplicateIdentity, missingPixel, alreadyOpened, storage(String), unsupportedVersion
    case invalidReceipt, identityUnavailable, invalidMailbox, invalidAvatar

    var errorDescription: String? {
        switch self {
        case .invalidInvitation: return "This Pixli invitation is incomplete or damaged. Ask your friend to share a new one."
        case .invalidMessage: return "This Pixel could not be verified."
        case .tooLarge: return "Choose a photo or video smaller than 20 MB."
        case .expired: return "This Pixel has expired."
        case .invalidSignature: return "The sender's signature does not match this Pixel."
        case .wrongRecipient: return "This Pixel belongs to a different device."
        case .unknownFriend: return "Add this person's invitation before exchanging Pixels."
        case .duplicateIdentity: return "That identity already exists with different keys."
        case .missingPixel: return "This Pixel is no longer available."
        case .alreadyOpened: return "This Pixel has already disappeared."
        case .storage(let message): return "Pixli could not safely save or remove this item. \(message)"
        case .unsupportedVersion: return "This Pixel needs a newer version of Pixli."
        case .invalidReceipt: return "The delivery confirmation could not be verified."
        case .identityUnavailable: return "Your identity key is unavailable. Unlock your iPhone and try again."
        case .invalidMailbox: return "Enter a valid HTTPS relay and mailbox."
        case .invalidAvatar: return "Choose a profile photo that can be resized to a small JPEG."
        }
    }
}

struct PeerCard: Codable, Hashable, Identifiable, Sendable {
    var displayName: String
    let agreementPublicKey: Data
    let signingPublicKey: Data
    var relayURL: String?
    var mailboxID: String?
    var dropToken: String?
    var avatarJPEG: Data?

    var id: String {
        var bytes = Data("Pixli.identity.v1\0".utf8)
        bytes.append(agreementPublicKey)
        bytes.append(signingPublicKey)
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
    var shortFingerprint: String {
        let bytes = Array(id.prefix(24))
        return stride(from: 0, to: bytes.count, by: 4).map { String(bytes[$0..<min($0 + 4, bytes.count)]) }.joined(separator: " ")
    }
    var invitation: String {
        // QR invitations stay compact. A profile photo travels only inside a
        // signed, encrypted Pixel after the recipient has pinned these keys.
        var compact = self
        compact.avatarJPEG = nil
        guard let data = try? PixelCoding.encoder.encode(compact) else { return "" }
        return "pixli://friend/" + data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func parseInvitation(_ source: String) throws -> PeerCard {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 8192 else { throw PixliError.invalidInvitation }
        let data: Data
        if text.hasPrefix("pixli://friend/") {
            var base64 = String(text.dropFirst("pixli://friend/".count)).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
            guard let decoded = Data(base64Encoded: base64) else { throw PixliError.invalidInvitation }
            data = decoded
        } else {
            data = Data(text.utf8)
        }
        var card = try PixelCoding.decoder.decode(PeerCard.self, from: data)
        // Profile images are accepted from authenticated encrypted messages,
        // never from optional fields inserted into a public invitation.
        card.avatarJPEG = nil
        try card.validate()
        return card
    }
    func validate() throws {
        guard agreementPublicKey.count == 32, signingPublicKey.count == 32,
              !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              displayName.count <= 40,
              !displayName.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw PixliError.invalidInvitation }
        _ = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: agreementPublicKey)
        _ = try Curve25519.Signing.PublicKey(rawRepresentation: signingPublicKey)
        if let avatarJPEG { try ProfileAvatar.validate(avatarJPEG) }
        if relayURL != nil || mailboxID != nil || dropToken != nil {
            guard let relayURL, relayURL.utf8.count <= 2048,
                  let components = URLComponents(string: relayURL),
                  components.scheme?.lowercased() == "https", components.host != nil,
                  components.user == nil, components.password == nil,
                  components.query == nil, components.fragment == nil,
                  let mailboxID, Self.validToken(mailboxID, minimum: 16),
                  let dropToken, Self.validToken(dropToken, minimum: 32) else { throw PixliError.invalidMailbox }
        }
    }
    private static func validToken(_ value: String, minimum: Int) -> Bool {
        value.count >= minimum && value.count <= 256 && value.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_").contains($0) }
    }
}

struct Friend: Codable, Identifiable, Hashable, Sendable {
    var card: PeerCard
    var verified: Bool
    let addedAt: Date
    // Optional so indexes saved before inbox pinning decode without a migration.
    var pinnedAt: Date?
    // The last authenticated profile revision, independent of inbox placement.
    var profileUpdatedAt: Date?
    var id: String { card.id }
    var isPinned: Bool { pinnedAt != nil }
}

/// Present metadata with a nil avatar explicitly clears an earlier profile photo.
/// Absent metadata is a legacy Pixel and leaves the stored profile unchanged.
struct PeerProfile: Codable, Sendable {
    let displayName: String
    let avatarJPEG: Data?
    let updatedAt: Date

    func validate(now: Date = Date()) throws {
        guard !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              displayName.count <= 40, displayName.utf8.count <= 256,
              !displayName.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              updatedAt.timeIntervalSince1970.isFinite, updatedAt.timeIntervalSince1970 >= 0,
              updatedAt.timeIntervalSince1970 < 100_000_000_000,
              updatedAt <= now.addingTimeInterval(300) else { throw PixliError.invalidMessage }
        if let avatarJPEG { try ProfileAvatar.validate(avatarJPEG) }
    }
}

struct PixelPayload: Codable, Identifiable, Sendable {
    static let maximumMediaBytes = 20 * 1024 * 1024
    static let maximumTransitAge: TimeInterval = 7 * 24 * 60 * 60
    static let storyLifetime: TimeInterval = 24 * 60 * 60

    var id: UUID
    var createdAt: Date
    var expiresAt: Date
    var lifetime: PixelLifetime
    var kind: PixelKind
    var data: Data
    var filename: String
    var isStory: Bool
    var senderProfile: PeerProfile?

    init(id: UUID = UUID(), createdAt: Date = Date(), expiresAt: Date? = nil,
         lifetime: PixelLifetime, kind: PixelKind, data: Data, filename: String, isStory: Bool = false,
         senderProfile: PeerProfile? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.expiresAt = expiresAt ?? createdAt.addingTimeInterval(isStory ? Self.storyLifetime : Self.maximumTransitAge)
        self.lifetime = isStory ? .permanent : lifetime
        self.kind = kind
        self.data = data
        self.filename = filename
        self.isStory = isStory
        self.senderProfile = senderProfile
    }
    var text: String? { kind == .text ? String(data: data, encoding: .utf8) : nil }

    func validate(now: Date = Date(), allowExpired: Bool = false) throws {
        guard !data.isEmpty, data.count <= Self.maximumMediaBytes else { throw PixliError.tooLarge }
        guard filename.utf8.count <= 180, !filename.isEmpty,
              filename == (filename as NSString).lastPathComponent,
              !filename.contains("\\"), !filename.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              createdAt.timeIntervalSince1970.isFinite, expiresAt.timeIntervalSince1970.isFinite,
              createdAt.timeIntervalSince1970 >= 0, expiresAt.timeIntervalSince1970 < 100_000_000_000,
              createdAt <= now.addingTimeInterval(300), expiresAt > createdAt,
              expiresAt.timeIntervalSince(createdAt) <= Self.maximumTransitAge + 1 else { throw PixliError.invalidMessage }
        if !allowExpired && expiresAt <= now { throw PixliError.expired }
        if isStory && (lifetime != .permanent || expiresAt.timeIntervalSince(createdAt) > Self.storyLifetime + 1) { throw PixliError.invalidMessage }
        if kind == .text && (data.count > 32 * 1024 || String(data: data, encoding: .utf8) == nil) { throw PixliError.invalidMessage }
        try senderProfile?.validate(now: now)
    }
}

struct StoredPixel: Codable, Identifiable, Sendable {
    let id: UUID
    let senderID: String
    let senderName: String
    let recipientID: String?
    let outgoing: Bool
    let kind: PixelKind
    let lifetime: PixelLifetime
    let createdAt: Date
    let expiresAt: Date
    let filename: String
    let isStory: Bool
    var state: PixelState
    var openedAt: Date?

    var isAvailable: Bool { state == .available || state == .queued }
    var isDisappearing: Bool { !lifetime.isPermanent && !isStory }

    /// Received permanent Pixels survive their transit expiry and remain reusable.
    func canOpenInChat(at date: Date) -> Bool {
        !outgoing && !isStory && state == .available && (lifetime.isPermanent || expiresAt > date)
    }

    /// Availability alone is insufficient: opening a permanent Pixel does not consume it.
    func isUnreadInChat(at date: Date) -> Bool {
        canOpenInChat(at: date) && openedAt == nil
    }
}

enum PixelCoding {
    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }
    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}
