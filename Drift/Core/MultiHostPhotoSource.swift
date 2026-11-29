import Foundation

/// Races at most two different hosts. A failed URL is replaced immediately,
/// while a successful photo cancels the remaining work and retains its original.
actor MultiHostPhotoSource: PhotoSource {
    private enum Attempt: @unchecked Sendable {
        case photo(ImageHost, DriftPhoto)
        case failed(ImageHost, Error)
        case deadline
    }

    private let providers: [ImageHost: any PhotoSource]
    private let legacyImgur: (any PhotoSource)?
    private let gate = SourceRequestGate()
    private let maximumAttempts: Int
    private let searchDuration: TimeInterval
    private let hostOrder: @Sendable ([ImageHost]) -> [ImageHost]
    private var cooldowns: [ImageHost: Date] = [:]

    init() {
        var sources: [ImageHost: any PhotoSource] = [:]
        var imgurConfiguration = SourceConfiguration()
        imgurConfiguration.maximumAttempts = 1
        imgurConfiguration.searchDuration = 4
        imgurConfiguration.requestTimeout = 4
        sources[.imgur] = RandomImgurSource(configuration: imgurConfiguration,
            transport: URLSessionImageTransport(),
            cacheDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("DriftHostCache/imgur", isDirectory: true))
        for host in ImageHost.allCases where host != .imgur { sources[host] = WebHostedPhotoSource(host: host) }
        providers = sources
        legacyImgur = RandomImgurSource()
        maximumAttempts = 36
        searchDuration = 30
        hostOrder = { @Sendable in $0.shuffled() }
    }

    init(providers: [ImageHost: any PhotoSource], legacyImgur: (any PhotoSource)? = nil, maximumAttempts: Int = 36,
         searchDuration: TimeInterval = 30,
         hostOrder: @escaping @Sendable ([ImageHost]) -> [ImageHost] = { @Sendable in $0.shuffled() }) {
        self.providers = providers
        self.legacyImgur = legacyImgur
        self.maximumAttempts = maximumAttempts
        self.searchDuration = searchDuration
        self.hostOrder = hostOrder
    }

    func next(excluding: Set<String>) async throws -> DriftPhoto {
        try await next(excluding: excluding, enabledHosts: [.imgur])
    }

    func next(excluding: Set<String>, enabledHosts: Set<ImageHost>) async throws -> DriftPhoto {
        try await gate.acquire()
        do {
            let result: DriftPhoto
            if enabledHosts == [.imgur], let legacyImgur {
                try checkCooldown(for: .imgur)
                do { result = try await legacyImgur.next(excluding: excluding) }
                catch { rememberCooldown(error, for: .imgur); throw error }
            } else {
                result = try await find(excluding: excluding, enabledHosts: enabledHosts)
            }
            await gate.release()
            return result
        } catch {
            await gate.release()
            throw error
        }
    }

    func photo(at url: URL) async throws -> DriftPhoto {
        guard let host = ImageHost.identify(url), let provider = providers[host] else { throw PhotoSourceError.invalidURL }
        try await gate.acquire()
        do {
            try checkCooldown(for: host)
            let photo: DriftPhoto
            if host == .imgur {
                let original: URL
                if host.isViewerURL(url) {
                    original = URL(string: "https://i.imgur.com/" + url.lastPathComponent + ".jpg")!
                } else { original = url }
                photo = try await (legacyImgur ?? provider).photo(at: original)
            } else {
                photo = try await provider.photo(at: url)
            }
            await gate.release()
            return photo
        } catch {
            rememberCooldown(error, for: host)
            await gate.release()
            throw error
        }
    }

    private func checkCooldown(for host: ImageHost) throws {
        if let until = cooldowns[host], until > Date() { throw PhotoSourceError.rateLimited(until: until) }
        cooldowns.removeValue(forKey: host)
    }

    private func rememberCooldown(_ error: Error, for host: ImageHost) {
        if let error = error as? PhotoSourceError, case .rateLimited(let until) = error {
            cooldowns[host] = max(cooldowns[host] ?? until, until)
        }
    }

    func removeCachedPhoto(_ photo: DriftPhoto) async {
        await providers[photo.host]?.removeCachedPhoto(photo)
        if photo.host == .imgur { await legacyImgur?.removeCachedPhoto(photo) }
    }

    func clearCache(keeping: Set<URL>) async {
        for provider in providers.values { await provider.clearCache(keeping: keeping) }
        await legacyImgur?.clearCache(keeping: keeping)
    }

    private func find(excluding: Set<String>, enabledHosts: Set<ImageHost>) async throws -> DriftPhoto {
        try Task.checkCancellation()
        let selected = ImageHost.allCases.filter { enabledHosts.contains($0) && providers[$0] != nil }
        guard !selected.isEmpty, maximumAttempts > 0 else { throw PhotoSourceError.unavailable }
        let now = Date()
        let available = selected.filter { cooldowns[$0].map { $0 <= now } ?? true }
        guard !available.isEmpty else {
            if let earliest = selected.compactMap({ cooldowns[$0] }).min() { throw PhotoSourceError.rateLimited(until: earliest) }
            throw PhotoSourceError.unavailable
        }
        let ordered = hostOrder(available)
        let providers = self.providers
        let duration = max(0.1, min(searchDuration, 60))
        return try await withThrowingTaskGroup(of: Attempt.self) { group in
            var running = Set<ImageHost>()
            var attempted = 0
            var cursor = 0
            var misses: [ImageHost: Int] = [:]
            var stopped = Set<ImageHost>()
            var lastFailure: Error = PhotoSourceError.unavailable
            var sawOffline = false
            var sawOtherFailure = false

            group.addTask {
                do { try await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000)) } catch {}
                return .deadline
            }

            func nextHost() -> ImageHost? {
                for _ in 0..<ordered.count {
                    let host = ordered[cursor % ordered.count]
                    cursor += 1
                    if !running.contains(host), !stopped.contains(host) { return host }
                }
                return nil
            }

            func enqueue(_ host: ImageHost) {
                guard let source = providers[host] else { return }
                attempted += 1
                running.insert(host)
                group.addTask {
                    do {
                        let photo = try await source.next(excluding: excluding)
                        if Task.isCancelled {
                            await source.removeCachedPhoto(photo)
                            throw CancellationError()
                        }
                        return .photo(host, photo)
                    } catch { return .failed(host, error) }
                }
            }

            for _ in 0..<min(2, min(ordered.count, maximumAttempts)) {
                if let host = nextHost() { enqueue(host) }
            }

            while let outcome = try await group.next() {
                if Task.isCancelled {
                    if case .photo(let host, let photo) = outcome { await providers[host]?.removeCachedPhoto(photo) }
                    await discardPending(&group)
                    throw CancellationError()
                }
                switch outcome {
                case .photo(let host, let photo):
                    running.remove(host)
                    guard photo.host == host, !excluding.contains(photo.id) else {
                        await providers[host]?.removeCachedPhoto(photo)
                        lastFailure = PhotoSourceError.unavailable
                        break
                    }
                    cooldowns.removeValue(forKey: host)
                    await discardPending(&group)
                    return photo
                case .failed(let host, let error):
                    running.remove(host)
                    if error is CancellationError { await discardPending(&group); throw error }
                    lastFailure = error
                    if let sourceError = error as? PhotoSourceError {
                        switch sourceError {
                        case .storageUnavailable:
                            await discardPending(&group)
                            throw sourceError
                        case .offline:
                            sawOffline = true
                            stopped.insert(host)
                        case .rateLimited(let until):
                            sawOtherFailure = true
                            cooldowns[host] = until
                            stopped.insert(host)
                        case .accessRestricted, .serverUnavailable:
                            sawOtherFailure = true
                            cooldowns[host] = Date().addingTimeInterval(60)
                            stopped.insert(host)
                        default:
                            sawOtherFailure = true
                            misses[host, default: 0] += 1
                            // Revisit other sources instead of repeatedly probing one dead gallery.
                            if ordered.count > 1, misses[host, default: 0] >= 4 { stopped.insert(host) }
                        }
                    } else { sawOtherFailure = true }
                case .deadline:
                    await discardPending(&group)
                    throw PhotoSourceError.unavailable
                }
                if attempted < maximumAttempts, let host = nextHost() { enqueue(host) }
                if running.isEmpty { await discardPending(&group); break }
            }
            if sawOffline && !sawOtherFailure { throw PhotoSourceError.offline }
            if let error = lastFailure as? PhotoSourceError, case .rateLimited = error { throw error }
            throw PhotoSourceError.unavailable
        }
    }

    private func discardPending(_ group: inout ThrowingTaskGroup<Attempt, Error>) async {
        group.cancelAll()
        // Await and discard any simultaneous winner; cancellation never leaves
        // an unused downloaded original behind in the temporary image cache.
        while !group.isEmpty {
            do {
                if let remaining = try await group.next(), case .photo(let host, let photo) = remaining {
                    await providers[host]?.removeCachedPhoto(photo)
                }
            } catch { continue }
        }
    }
}
