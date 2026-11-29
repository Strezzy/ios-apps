import Foundation
import CryptoKit
import UniformTypeIdentifiers

/// A source is a small, shuffled pool refreshed from ordinary host web pages.
/// Pool entries are URLs, never bundled demo images or downloaded thumbnails.
actor WebHostedPhotoSource: PhotoSource {
    nonisolated let host: ImageHost
    private let transport: any ImageDownloadTransport
    private let configuration: SourceConfiguration
    private let clock: any SourceClock
    private let discoveryURLs: [URL]
    private let cacheDirectory: URL
    private let incomingDirectory: URL
    private let gate = SourceRequestGate()
    private var pool: [URL] = []
    private var pages: [URL] = []
    private var refreshedAt = Date.distantPast
    private var nextRequestAt = Date.distantPast
    private var cooldownUntil: Date?
    private var prepared = false

    init(host: ImageHost, discoveryURLs: [URL]? = nil,
         transport: (any ImageDownloadTransport)? = nil,
         configuration: SourceConfiguration = SourceConfiguration(),
         clock: any SourceClock = SystemSourceClock(), cacheDirectory: URL? = nil) {
        self.host = host
        self.discoveryURLs = discoveryURLs ?? HostDiscoveryCatalog.pages(for: host)
        self.transport = transport ?? URLSessionImageTransport(allowedDomains: host.allowedDomains)
        self.configuration = configuration
        self.clock = clock
        self.cacheDirectory = cacheDirectory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("DriftHostCache", isDirectory: true).appendingPathComponent(host.rawValue, isDirectory: true)
        self.incomingDirectory = self.cacheDirectory.appendingPathComponent("Incoming", isDirectory: true)
    }

    func next(excluding: Set<String>) async throws -> DriftPhoto {
        try await gate.acquire()
        do {
            let result = try await find(excluding: excluding)
            await gate.release()
            return result
        } catch {
            await gate.release()
            throw mapped(error)
        }
    }

    func photo(at url: URL) async throws -> DriftPhoto {
        guard host.isMediaURL(url) || host.isViewerURL(url) else { throw PhotoSourceError.invalidURL }
        try await gate.acquire()
        do {
            try prepare()
            let deadline = clock.now().addingTimeInterval(12)
            let result = try await resolve(url, deadline: deadline)
            await gate.release()
            return result
        } catch {
            await gate.release()
            throw mapped(error)
        }
    }

    func removeCachedPhoto(_ photo: DriftPhoto) async {
        guard owns(photo.fileURL) else { return }
        try? FileManager.default.removeItem(at: photo.fileURL)
    }

    func clearCache(keeping: Set<URL>) async {
        guard let files = try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil) else { return }
        let retained = Set(keeping.map(\.standardizedFileURL))
        for file in files where owns(file) && !retained.contains(file.standardizedFileURL) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func find(excluding: Set<String>) async throws -> DriftPhoto {
        try Task.checkCancellation()
        try prepare()
        try checkCooldown()
        let deadline = clock.now().addingTimeInterval(12)
        if clock.now().timeIntervalSince(refreshedAt) > 120 {
            pool.removeAll()
            pages.removeAll()
            refreshedAt = clock.now()
        }
        pool.removeAll { excluding.contains(Self.photoID(host: host, url: $0)) }
        if pool.isEmpty {
            if pages.isEmpty { pages = discoveryURLs.shuffled() }
            var pageCount = 0
            // Two document reads cover an index followed by one public sitemap.
            while pool.isEmpty, !pages.isEmpty, pageCount < 2 {
                let page = pages.removeFirst()
                let links = try await readPage(page, deadline: deadline)
                pages.append(contentsOf: links.nextPages.filter { !pages.contains($0) }.shuffled().prefix(12))
                let candidates = links.originals.isEmpty ? links.viewers : links.originals
                pool = Array(candidates.filter { !excluding.contains(Self.photoID(host: host, url: $0)) }.shuffled().prefix(160))
                pageCount += 1
            }
        }
        guard let candidate = pool.first ?? HostDiscoveryCatalog.randomViewer(for: host) else { throw PhotoSourceError.unavailable }
        if !pool.isEmpty { pool.removeFirst() }
        return try await resolve(candidate, deadline: deadline)
    }

    private func resolve(_ candidate: URL, deadline: Date) async throws -> DriftPhoto {
        try Task.checkCancellation()
        let original: URL
        if host.isMediaURL(candidate) { original = candidate }
        else {
            let links = try await readPage(candidate, deadline: deadline)
            guard let first = links.originals.first else { throw PhotoSourceError.unavailable }
            original = first
        }
        let download = try await request(original, maximumBytes: configuration.maximumBytes, deadline: deadline, accepts: "image/*")
        defer { try? FileManager.default.removeItem(at: download.fileURL) }
        try validateStatus(download.response)
        guard let final = download.response.url, host.allows(final),
              let mime = download.response.mimeType?.lowercased(), mime.hasPrefix("image/"), mime != "image/svg+xml",
              download.byteCount > 0 else { throw PhotoSourceError.unsupportedImage }
        let decoded = try await ImageFileDecoder.decode(download.fileURL, configuration: configuration)
        try Task.checkCancellation()
        let id = Self.photoID(host: host, url: original)
        let ext = UTType(decoded.typeIdentifier)?.preferredFilenameExtension ?? "img"
        let target = cacheDirectory.appendingPathComponent("image-\(UUID().uuidString).\(ext)")
        do {
            try FileManager.default.moveItem(at: download.fileURL, to: target)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: target.path)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw PhotoSourceError.storageUnavailable
        }
        return DriftPhoto(id: id, sourceURL: original, fileURL: target, preview: decoded.preview,
                          pixelWidth: decoded.width, pixelHeight: decoded.height, byteCount: download.byteCount,
                          typeIdentifier: decoded.typeIdentifier, isAnimated: decoded.isAnimated, host: host)
    }

    private func readPage(_ url: URL, deadline: Date) async throws -> HostPageParser.Links {
        guard host.allows(url) else { throw PhotoSourceError.invalidURL }
        let download = try await request(url, maximumBytes: 2_500_000, deadline: deadline,
                                         accepts: "text/html,application/xhtml+xml,application/xml,text/xml,application/gzip")
        defer { try? FileManager.default.removeItem(at: download.fileURL) }
        try validateStatus(download.response)
        guard let finalURL = download.response.url, host.allows(finalURL) else { throw PhotoSourceError.accessRestricted }
        let data = try BoundedGzip.decoded(Data(contentsOf: download.fileURL))
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw PhotoSourceError.invalidResponse
        }
        try Task.checkCancellation()
        if text.contains("<urlset") || text.contains("<sitemapindex") {
            return HostPageParser.sitemapLinks(text, host: host)
        }
        return HostPageParser.parse(text, baseURL: finalURL, host: host)
    }

    private func request(_ url: URL, maximumBytes: Int64, deadline: Date, accepts: String) async throws -> DownloadedImage {
        try Task.checkCancellation()
        try checkCooldown()
        guard host.allows(url) else { throw PhotoSourceError.invalidURL }
        let pause = nextRequestAt.timeIntervalSince(clock.now())
        if pause > 0 { try await clock.sleep(seconds: min(pause, max(0, deadline.timeIntervalSince(clock.now())))) }
        let remaining = deadline.timeIntervalSince(clock.now())
        guard remaining > 0 else { throw PhotoSourceError.unavailable }
        nextRequestAt = clock.now().addingTimeInterval(configuration.requestSpacing)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: min(accepts == "image/*" ? 8 : 4, remaining))
        request.setValue(accepts, forHTTPHeaderField: "Accept")
        request.setValue("Drift/1.1 (iOS)", forHTTPHeaderField: "User-Agent")
        return try await transport.download(request, maximumBytes: maximumBytes, directory: incomingDirectory)
    }

    private func validateStatus(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200: return
        case 429:
            let until = RandomImgurSource.retryDate(response.value(forHTTPHeaderField: "Retry-After"), now: clock.now())
            cooldownUntil = max(cooldownUntil ?? until, until)
            throw PhotoSourceError.rateLimited(until: until)
        case 401, 403, 451: throw PhotoSourceError.accessRestricted
        case 404, 410: throw PhotoSourceError.unavailable
        case 500...599: throw PhotoSourceError.serverUnavailable
        default: throw PhotoSourceError.invalidResponse
        }
    }

    private func checkCooldown() throws {
        if let until = cooldownUntil, until > clock.now() { throw PhotoSourceError.rateLimited(until: until) }
        cooldownUntil = nil
    }

    private func prepare() throws {
        guard !prepared else { return }
        do {
            if FileManager.default.fileExists(atPath: cacheDirectory.path) { try FileManager.default.removeItem(at: cacheDirectory) }
            try FileManager.default.createDirectory(at: incomingDirectory, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var directory = cacheDirectory
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try directory.setResourceValues(attributes)
            prepared = true
        } catch { throw PhotoSourceError.storageUnavailable }
    }

    private func owns(_ url: URL) -> Bool {
        url.isFileURL && url.deletingLastPathComponent().standardizedFileURL == cacheDirectory.standardizedFileURL &&
            url.lastPathComponent.hasPrefix("image-")
    }

    private func mapped(_ error: Error) -> Error {
        if error is CancellationError { return CancellationError() }
        guard let error = error as? URLError else { return error }
        switch error.code {
        case .cancelled: return CancellationError()
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: return PhotoSourceError.offline
        case .userAuthenticationRequired, .clientCertificateRequired, .clientCertificateRejected: return PhotoSourceError.accessRestricted
        default: return PhotoSourceError.serverUnavailable
        }
    }

    nonisolated static func photoID(host: ImageHost, url: URL) -> String {
        host.rawValue + ":" + SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
