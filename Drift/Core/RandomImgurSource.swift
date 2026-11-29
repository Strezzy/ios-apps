import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

struct SourceConfiguration: Sendable {
    var maximumAttempts = 36
    var searchDuration: TimeInterval = 30
    var requestTimeout: TimeInterval = 8
    var requestSpacing: TimeInterval = 0.35
    var maximumBytes: Int64 = 50_000_000
    var maximumPixels: Int64 = 100_000_000
    var maximumImageEdge = 32_768
    var previewMaximumEdge = 2_560
}

protocol SourceClock: Sendable {
    func now() -> Date
    func sleep(seconds: TimeInterval) async throws
}

struct SystemSourceClock: SourceClock {
    func now() -> Date { Date() }

    func sleep(seconds: TimeInterval) async throws {
        try Task.checkCancellation()
        if seconds > 0 {
            try await Task.sleep(nanoseconds: UInt64(min(seconds, 86_400) * 1_000_000_000))
        }
    }
}

struct DownloadedImage: @unchecked Sendable {
    let fileURL: URL
    let response: HTTPURLResponse
    let byteCount: Int64
}

protocol ImageDownloadTransport: Sendable {
    func download(_ request: URLRequest, maximumBytes: Int64, directory: URL) async throws -> DownloadedImage
}

/// The search is deliberately bounded: a single sequential request, a deadline, and a
/// shared cooldown. No gallery API, account credentials, or persistent browsing history.
actor RandomImgurSource: PhotoSource {
    private let configuration: SourceConfiguration
    private let transport: any ImageDownloadTransport
    private let clock: any SourceClock
    private let identifierGenerator: @Sendable () -> String
    private let cacheDirectory: URL
    private let incomingDirectory: URL
    private let gate = SourceRequestGate()
    private var cooldownUntil: Date?
    private var nextRequestAt = Date.distantPast
    private var preparedCache = false

    init() {
        configuration = SourceConfiguration()
        transport = URLSessionImageTransport()
        clock = SystemSourceClock()
        identifierGenerator = { @Sendable in Self.randomIdentifier() }
        cacheDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("DriftMediaCache", isDirectory: true)
        incomingDirectory = cacheDirectory.appendingPathComponent("Incoming", isDirectory: true)
    }

    init(
        configuration: SourceConfiguration,
        transport: any ImageDownloadTransport,
        clock: any SourceClock = SystemSourceClock(),
        cacheDirectory: URL,
        identifierGenerator: @escaping @Sendable () -> String = { @Sendable in RandomImgurSource.randomIdentifier() }
    ) {
        self.configuration = configuration
        self.transport = transport
        self.clock = clock
        self.cacheDirectory = cacheDirectory
        self.incomingDirectory = cacheDirectory.appendingPathComponent("Incoming", isDirectory: true)
        self.identifierGenerator = identifierGenerator
    }

    func next(excluding: Set<String>) async throws -> DriftPhoto {
        try await gate.acquire()
        do {
            let result = try await findNext(excluding: excluding)
            await gate.release()
            return result
        } catch {
            await gate.release()
            throw error
        }
    }

    func photo(at url: URL) async throws -> DriftPhoto {
        // Validate before touching the network, cache, or request queue.
        let validated = try Self.validatedURL(url)
        try await gate.acquire()
        do {
            try Task.checkCancellation()
            try checkCooldown()
            try prepareCache()
            let result = try await fetch(validated.url, id: validated.id, deadline: clock.now().addingTimeInterval(configuration.searchDuration))
            await gate.release()
            return result
        } catch {
            await gate.release()
            throw Self.mappedError(error)
        }
    }

    func removeCachedPhoto(_ photo: DriftPhoto) async {
        guard ownsCachedFile(photo.fileURL) else { return }
        try? FileManager.default.removeItem(at: photo.fileURL)
    }

    func clearCache(keeping: Set<URL>) async {
        let keep = Set(keeping.map(\.standardizedFileURL))
        guard let contents = try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil) else { return }
        for url in contents where ownsCachedFile(url) && !keep.contains(url.standardizedFileURL) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    static func randomIdentifier() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        var generator = SystemRandomNumberGenerator()
        return String((0..<5).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &generator)] })
    }

    /// Thumbnail suffixes would produce six/eight characters and are intentionally rejected.
    static func validatedURL(_ url: URL) throws -> (id: String, url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https",
              parts.host?.lowercased() == "i.imgur.com",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.fragment == nil else { throw PhotoSourceError.invalidURL }
        let path = parts.percentEncodedPath
        guard path.first == "/", path.dropFirst().contains("/") == false else { throw PhotoSourceError.invalidURL }
        let nameParts = path.dropFirst().split(separator: ".", omittingEmptySubsequences: false)
        guard nameParts.count == 2 else { throw PhotoSourceError.invalidURL }
        let id = String(nameParts[0])
        let ext = String(nameParts[1]).lowercased()
        guard [5, 7].contains(id.utf8.count), id.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
        }), ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif"].contains(ext),
              let canonical = URL(string: "https://i.imgur.com/\(id).\(ext)") else { throw PhotoSourceError.invalidURL }
        return (id, canonical)
    }

    private func findNext(excluding: Set<String>) async throws -> DriftPhoto {
        try Task.checkCancellation()
        try checkCooldown()
        try prepareCache()
        let deadline = clock.now().addingTimeInterval(configuration.searchDuration)
        var tried = excluding
        for _ in 0..<max(0, configuration.maximumAttempts) {
            try Task.checkCancellation()
            guard clock.now() < deadline else { throw PhotoSourceError.unavailable }
            let id = identifierGenerator()
            guard tried.insert(id).inserted else { continue }
            let candidate = try Self.validatedURL(URL(string: "https://i.imgur.com/\(id).jpg")!)
            do {
                return try await fetch(candidate.url, id: candidate.id, deadline: deadline)
            } catch {
                let mapped = Self.mappedError(error)
                switch mapped {
                case PhotoSourceError.unavailable, PhotoSourceError.unsupportedImage, PhotoSourceError.imageTooLarge:
                    continue
                default:
                    throw mapped
                }
            }
        }
        throw PhotoSourceError.unavailable
    }

    private func fetch(_ url: URL, id: String, deadline: Date) async throws -> DriftPhoto {
        try Task.checkCancellation()
        try checkCooldown()
        let pause = nextRequestAt.timeIntervalSince(clock.now())
        if pause > 0 {
            guard clock.now().addingTimeInterval(pause) < deadline else { throw PhotoSourceError.unavailable }
            try await clock.sleep(seconds: pause)
        }
        try Task.checkCancellation()
        let remaining = deadline.timeIntervalSince(clock.now())
        guard remaining > 0 else { throw PhotoSourceError.unavailable }
        nextRequestAt = clock.now().addingTimeInterval(configuration.requestSpacing)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: min(configuration.requestTimeout, remaining))
        request.httpMethod = "GET"
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        request.setValue("Drift/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        let downloaded: DownloadedImage
        do {
            downloaded = try await transport.download(request, maximumBytes: configuration.maximumBytes, directory: incomingDirectory)
        } catch {
            throw Self.mappedError(error)
        }
        defer { try? FileManager.default.removeItem(at: downloaded.fileURL) }
        try Task.checkCancellation()
        try validateResponse(downloaded.response)
        guard downloaded.byteCount > 0 else { throw PhotoSourceError.unsupportedImage }
        guard downloaded.byteCount <= configuration.maximumBytes else { throw PhotoSourceError.imageTooLarge }
        let decoded = try await ImageFileDecoder.decode(downloaded.fileURL, configuration: configuration)
        try Task.checkCancellation()
        let ext = UTType(decoded.typeIdentifier)?.preferredFilenameExtension ?? "img"
        let destination = cacheDirectory.appendingPathComponent("image-\(id)-\(UUID().uuidString).\(ext)")
        do {
            try FileManager.default.moveItem(at: downloaded.fileURL, to: destination)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: destination.path)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw PhotoSourceError.storageUnavailable
        }
        return DriftPhoto(id: id, sourceURL: url, fileURL: destination, preview: decoded.preview,
                          pixelWidth: decoded.width, pixelHeight: decoded.height, byteCount: downloaded.byteCount,
                          typeIdentifier: decoded.typeIdentifier, isAnimated: decoded.isAnimated)
    }

    private func validateResponse(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200: break
        case 429:
            let until = Self.retryDate(response.value(forHTTPHeaderField: "Retry-After"), now: clock.now())
            cooldownUntil = max(cooldownUntil ?? until, until)
            throw PhotoSourceError.rateLimited(until: cooldownUntil!)
        case 401, 403, 451: throw PhotoSourceError.accessRestricted
        case 404, 410: throw PhotoSourceError.unavailable
        case 500...599: throw PhotoSourceError.serverUnavailable
        default: throw PhotoSourceError.invalidResponse
        }
        guard let finalURL = response.url, finalURL.scheme?.lowercased() == "https", finalURL.host?.lowercased() == "i.imgur.com" else {
            throw PhotoSourceError.accessRestricted
        }
        let removedNames = ["removed.png", "blockedimage.png", "image_removed.png", "overcapacity.png"]
        guard !removedNames.contains(finalURL.lastPathComponent.lowercased()) else { throw PhotoSourceError.unavailable }
        guard let mime = response.mimeType?.lowercased(), mime.hasPrefix("image/"), mime != "image/svg+xml" else {
            throw PhotoSourceError.unsupportedImage
        }
    }

    private func checkCooldown() throws {
        if let until = cooldownUntil {
            if until > clock.now() { throw PhotoSourceError.rateLimited(until: until) }
            cooldownUntil = nil
        }
    }

    static func retryDate(_ value: String?, now: Date) -> Date {
        if let value, let seconds = TimeInterval(value.trimmingCharacters(in: .whitespacesAndNewlines)), seconds.isFinite, seconds >= 0 {
            return now.addingTimeInterval(max(1, seconds))
        }
        if let value {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            if let date = formatter.date(from: value) { return max(date, now.addingTimeInterval(1)) }
        }
        return now.addingTimeInterval(60)
    }

    private func prepareCache() throws {
        guard !preparedCache else { return }
        do {
            // This directory is private, temporary, and dedicated to this source. Any
            // previous process's files are stale; nothing here is browsing history.
            if FileManager.default.fileExists(atPath: cacheDirectory.path) {
                try FileManager.default.removeItem(at: cacheDirectory)
            }
            try FileManager.default.createDirectory(at: incomingDirectory, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var directory = cacheDirectory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            preparedCache = true
        } catch { throw PhotoSourceError.storageUnavailable }
    }

    private func ownsCachedFile(_ url: URL) -> Bool {
        url.isFileURL && url.deletingLastPathComponent().standardizedFileURL == cacheDirectory.standardizedFileURL && url.lastPathComponent.hasPrefix("image-")
    }

    private static func mappedError(_ error: Error) -> Error {
        if error is CancellationError { return CancellationError() }
        guard let networkError = error as? URLError else { return error }
        switch networkError.code {
        case .cancelled: return CancellationError()
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return PhotoSourceError.offline
        case .userAuthenticationRequired, .clientCertificateRequired, .clientCertificateRejected:
            return PhotoSourceError.accessRestricted
        default: return PhotoSourceError.serverUnavailable
        }
    }
}

private struct DecodedImage: @unchecked Sendable {
    let preview: UIImage
    let width: Int
    let height: Int
    let typeIdentifier: String
    let isAnimated: Bool
}

private enum ImageFileDecoder {
    // Exact legacy removed-image PNG header identified by the reference site's
    // published fingerprint: 161 × 81, indexed 1-bit, two palette entries.
    // The header/CRC match is deliberately narrower than a dimensions-only filter.
    private static let legacyRemovedPNGHeader = Data([
        0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
        0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0xa1, 0x00, 0x00, 0x00, 0x51,
        0x01, 0x03, 0x00, 0x00, 0x00, 0x80, 0x0d, 0x54,
        0xec, 0x00, 0x00, 0x00, 0x06, 0x50, 0x4c, 0x54, 0x45
    ])

    static func decode(_ fileURL: URL, configuration: SourceConfiguration) async throws -> DecodedImage {
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let handle = try FileHandle(forReadingFrom: fileURL)
            let prefix = try handle.read(upToCount: legacyRemovedPNGHeader.count)
            try handle.close()
            if prefix == legacyRemovedPNGHeader { throw PhotoSourceError.unavailable }
            guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  CGImageSourceGetStatus(source) == .statusComplete,
                  let sourceType = CGImageSourceGetType(source),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                  let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
                  width > 0, height > 0 else { throw PhotoSourceError.unsupportedImage }
            guard width <= configuration.maximumImageEdge, height <= configuration.maximumImageEdge,
                  Int64(width) * Int64(height) <= configuration.maximumPixels else { throw PhotoSourceError.imageTooLarge }
            try Task.checkCancellation()
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: configuration.previewMaximumEdge,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw PhotoSourceError.unsupportedImage
            }
            try Task.checkCancellation()
            let typeIdentifier = sourceType as String
            let animatedTypes = ["com.compuserve.gif", "public.png", "org.webmproject.webp"]
            return DecodedImage(preview: UIImage(cgImage: thumbnail), width: width, height: height,
                                typeIdentifier: typeIdentifier,
                                isAnimated: CGImageSourceGetCount(source) > 1 && animatedTypes.contains(typeIdentifier))
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}

/// Actor reentrancy must not turn prefetch + refresh into simultaneous requests.
private actor SourceRequestGate {
    private var held = false
    private var waiters: [(UUID, CheckedContinuation<Void, Error>)] = []

    func acquire() async throws {
        try Task.checkCancellation()
        if !held { held = true; return }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()) }
                else { waiters.append((id, continuation)) }
            }
        } onCancel: { Task { await self.cancel(id) } }
    }

    func release() {
        if waiters.isEmpty { held = false }
        else { waiters.removeFirst().1.resume() }
    }

    private func cancel(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.0 == id }) else { return }
        waiters.remove(at: index).1.resume(throwing: CancellationError())
    }
}
