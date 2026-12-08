import Foundation
import CryptoKit
import Security

/// Keychain storage uses device-only, unlocked access. Test instances never touch Keychain.
final class IdentityVault {
    struct Secrets: Codable {
        let agreement: Data
        let signing: Data
    }
    private let service: String
    private let inMemory: Bool
    private var memory: [String: Data] = [:]

    init(service: String = "com.billy.pixli.v1", inMemory: Bool = false) {
        self.service = service
        self.inMemory = inMemory
    }

    func identity(createIfMissing: Bool = true) throws -> Secrets {
        if let bytes = try read("identity") {
            let secrets = try PixelCoding.decoder.decode(Secrets.self, from: bytes)
            _ = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: secrets.agreement)
            _ = try Curve25519.Signing.PrivateKey(rawRepresentation: secrets.signing)
            return secrets
        }
        guard createIfMissing else { throw PixliError.identityUnavailable }
        let secrets = Secrets(agreement: Curve25519.KeyAgreement.PrivateKey().rawRepresentation,
                              signing: Curve25519.Signing.PrivateKey().rawRepresentation)
        try write(PixelCoding.encoder.encode(secrets), account: "identity")
        return secrets
    }

    func metadataKey(createIfMissing: Bool = true) throws -> SymmetricKey {
        try symmetricKey(account: "metadata", createIfMissing: createIfMissing)
    }
    func pixelKey(_ id: UUID, createIfMissing: Bool = false) throws -> SymmetricKey {
        try symmetricKey(account: "pixel.\(id.uuidString.lowercased())", createIfMissing: createIfMissing)
    }
    func removePixelKey(_ id: UUID) throws { try remove("pixel.\(id.uuidString.lowercased())") }
    func hasPixelKey(_ id: UUID) throws -> Bool { try read("pixel.\(id.uuidString.lowercased())") != nil }

    func read(_ account: String) throws -> Data? {
        if inMemory { return memory[account] }
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw PixliError.storage("Keychain read failed (\(status)).")
        }
        return data
    }
    func write(_ data: Data, account: String) throws {
        if inMemory { memory[account] = data; return }
        let query = baseQuery(account)
        let attributes: [String: Any] = [kSecValueData as String: data,
                                          kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addition = query
            attributes.forEach { addition[$0.key] = $0.value }
            status = SecItemAdd(addition as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw PixliError.storage("Keychain write failed (\(status)).") }
    }
    func remove(_ account: String) throws {
        if inMemory { memory.removeValue(forKey: account); return }
        let status = SecItemDelete(baseQuery(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PixliError.storage("Keychain removal failed (\(status)).")
        }
    }
    private func symmetricKey(account: String, createIfMissing: Bool) throws -> SymmetricKey {
        if let bytes = try read(account) {
            guard bytes.count == 32 else { throw PixliError.storage("The encryption key is damaged.") }
            return SymmetricKey(data: bytes)
        }
        guard createIfMissing else { throw PixliError.missingPixel }
        let key = SymmetricKey(size: .bits256)
        try write(key.withUnsafeBytes { Data($0) }, account: account)
        return key
    }
    private func baseQuery(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }
}
