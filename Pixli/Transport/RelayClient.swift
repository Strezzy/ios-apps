import Foundation

struct RelayCredentials: Codable {
    let server: String
    let id: String
    let readToken: String
    let dropToken: String
}

struct RelayMessage: Decodable {
    let id: String
    let bytes: Int
    let expiresAt: Double
}

enum RelayError: LocalizedError {
    case invalidURL, noMailbox, rejected(Int), invalidResponse, tooLarge
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Use a complete HTTPS server address, without a username, query, or fragment."
        case .noMailbox: return "This friend has not shared an internet mailbox. Connect nearby to send."
        case .rejected(let status):
            switch status {
            case 401: return "The mailbox invitation or access key is no longer valid."
            case 409: return "The server rejected a conflicting delivery."
            case 413: return "This Pixel is too large for the mailbox."
            case 429: return "The mailbox is busy. Pixli will retry shortly."
            case 507: return "The mailbox is full. Pixli will retry after space is available."
            default: return "The mailbox could not complete this request (\(status))."
            }
        case .invalidResponse: return "The server did not return a valid Pixli response."
        case .tooLarge: return "The mailbox returned an oversized item."
        }
    }
}

private final class NoRelayRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class RelayClient {
    static let maximumWireBytes = 32 * 1024 * 1024 + 65
    private let delegate = NoRelayRedirects()
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 90
        config.waitsForConnectivity = false
        session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    static func validatedServer(_ text: String) throws -> URL {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            throw RelayError.invalidURL
        }
        parts.scheme = "https"
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        guard let url = parts.url else { throw RelayError.invalidURL }
        return url
    }

    func register(server: String, registrationToken: String) async throws -> RelayCredentials {
        let base = try Self.validatedServer(server)
        let token = registrationToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.count >= 32, token.count <= 256 else { throw RelayError.rejected(401) }
        var request = makeRequest(base.appendingPathComponent("v1/mailboxes"), token: token, method: "POST")
        request.httpBody = Data()
        let data = try await requestJSON(request)
        struct Registration: Decodable { let id: String; let readToken: String; let dropToken: String }
        let value = try JSONDecoder().decode(Registration.self, from: data)
        guard Self.validToken(value.id), Self.validToken(value.readToken), Self.validToken(value.dropToken) else {
            throw RelayError.invalidResponse
        }
        return RelayCredentials(server: base.absoluteString, id: value.id, readToken: value.readToken, dropToken: value.dropToken)
    }

    func put(_ data: Data, id: UUID, to card: PeerCard, expiresAt: Date) async throws {
        guard let server = card.relayURL, let mailbox = card.mailboxID, let token = card.dropToken else { throw RelayError.noMailbox }
        guard data.count <= Self.maximumWireBytes else { throw RelayError.tooLarge }
        let url = try Self.validatedServer(server).appendingPathComponent("v1/mailboxes").appendingPathComponent(mailbox)
            .appendingPathComponent("messages").appendingPathComponent(id.uuidString.lowercased())
        var request = makeRequest(url, token: token, method: "POST")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let ttl = min(86_400, Int(expiresAt.timeIntervalSinceNow.rounded(.down)))
        guard ttl > 0 else { throw PixliError.expired }
        request.setValue(String(ttl), forHTTPHeaderField: "X-Pixli-TTL")
        request.httpBody = data
        _ = try await requestJSON(request)
    }

    func list(_ credentials: RelayCredentials) async throws -> [RelayMessage] {
        let request = makeRequest(try mailboxURL(credentials).appendingPathComponent("messages"), token: credentials.readToken)
        struct Listing: Decodable { let messages: [RelayMessage] }
        let listing = try JSONDecoder().decode(Listing.self, from: await requestJSON(request))
        guard listing.messages.count <= 100 else { throw RelayError.invalidResponse }
        return listing.messages
    }

    func fetch(_ id: String, credentials: RelayCredentials) async throws -> Data {
        guard UUID(uuidString: id) != nil else { throw RelayError.invalidResponse }
        let url = try mailboxURL(credentials).appendingPathComponent("messages").appendingPathComponent(id)
        let (temporary, response) = try await session.download(for: makeRequest(url, token: credentials.readToken))
        defer { try? FileManager.default.removeItem(at: temporary) }
        try check(response)
        let attributes = try FileManager.default.attributesOfItem(atPath: temporary.path)
        guard let size = attributes[.size] as? NSNumber, size.intValue <= Self.maximumWireBytes else { throw RelayError.tooLarge }
        return try Data(contentsOf: temporary, options: .mappedIfSafe)
    }

    func acknowledge(_ id: String, credentials: RelayCredentials) async throws {
        guard UUID(uuidString: id) != nil else { throw RelayError.invalidResponse }
        let url = try mailboxURL(credentials).appendingPathComponent("messages").appendingPathComponent(id)
        _ = try await requestJSON(makeRequest(url, token: credentials.readToken, method: "DELETE"))
    }

    func remove(_ credentials: RelayCredentials) async throws {
        _ = try await requestJSON(makeRequest(try mailboxURL(credentials), token: credentials.readToken, method: "DELETE"))
    }

    private func mailboxURL(_ credentials: RelayCredentials) throws -> URL {
        try Self.validatedServer(credentials.server).appendingPathComponent("v1/mailboxes").appendingPathComponent(credentials.id)
    }
    private func makeRequest(_ url: URL, token: String, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        return request
    }
    private func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw RelayError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw RelayError.rejected(http.statusCode) }
    }
    private func requestJSON(_ request: URLRequest) async throws -> Data {
        let limit = 256 * 1024
        let (bytes, response) = try await session.bytes(for: request)
        try check(response)
        guard response.expectedContentLength <= Int64(limit) else { throw RelayError.tooLarge }
        var data = Data()
        data.reserveCapacity(min(limit, max(0, Int(response.expectedContentLength))))
        for try await byte in bytes {
            guard data.count < limit else { throw RelayError.tooLarge }
            data.append(byte)
        }
        return data
    }
    private static func validToken(_ value: String) -> Bool {
        value.count == 43 && value.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }
    }
}
