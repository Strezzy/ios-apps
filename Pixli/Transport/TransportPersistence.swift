import Foundation
import CryptoKit

struct PendingReceipt: Codable {
    let transportID: UUID
    let pixelID: UUID
    let recipientID: String
    let bytes: Data
    let expiresAt: Date
}

/// Independent device-only keychain capabilities, with encrypted receipt retry state.
final class TransportPersistence {
    private let vault = IdentityVault(service: "com.billy.pixli.transport.v1")
    private let directory: URL
    private let receiptsURL: URL

    init() throws {
        directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("PixliTransport", isDirectory: true)
        receiptsURL = directory.appendingPathComponent("receipts.sealed")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                              attributes: [.protectionKey: FileProtectionType.complete])
        var target = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try target.setResourceValues(values)
    }

    func mailbox() throws -> RelayCredentials? {
        guard let data = try vault.read("mailbox") else { return nil }
        return try PixelCoding.decoder.decode(RelayCredentials.self, from: data)
    }
    func saveMailbox(_ mailbox: RelayCredentials?) throws {
        if let mailbox { try vault.write(PixelCoding.encoder.encode(mailbox), account: "mailbox") }
        else { try vault.remove("mailbox") }
    }
    func receipts() throws -> [PendingReceipt] {
        guard FileManager.default.fileExists(atPath: receiptsURL.path) else { return [] }
        let data = try Data(contentsOf: receiptsURL)
        guard data.count <= 2 * 1024 * 1024 else { throw PixliError.storage("Delivery retry data is oversized.") }
        let box = try AES.GCM.SealedBox(combined: data)
        let plain = try AES.GCM.open(box, using: receiptKey(create: false), authenticating: Data("Pixli.receipts.v1".utf8))
        return try PixelCoding.decoder.decode([PendingReceipt].self, from: plain).filter { $0.expiresAt > Date() }
    }
    func saveReceipts(_ receipts: [PendingReceipt]) throws {
        guard receipts.count <= 512 else { throw PixliError.storage("Delivery confirmation queue is full. Reconnect to send confirmations.") }
        let bytes = try PixelCoding.encoder.encode(receipts)
        guard let encrypted = try AES.GCM.seal(bytes, using: receiptKey(create: true), authenticating: Data("Pixli.receipts.v1".utf8)).combined else {
            throw PixliError.storage("Delivery retry state could not be encrypted.")
        }
        try encrypted.write(to: receiptsURL, options: [.atomic, .completeFileProtection])
    }
    private func receiptKey(create: Bool) throws -> SymmetricKey {
        if let data = try vault.read("receipt-key"), data.count == 32 { return SymmetricKey(data: data) }
        guard create else { throw PixliError.storage("Delivery retry key is unavailable.") }
        let key = SymmetricKey(size: .bits256)
        try vault.write(key.withUnsafeBytes { Data($0) }, account: "receipt-key")
        return key
    }
}
