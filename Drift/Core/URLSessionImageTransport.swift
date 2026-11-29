import Foundation

struct URLSessionImageTransport: ImageDownloadTransport {
    var allowedDomains: Set<String> = ["i.imgur.com"]

    func download(_ request: URLRequest, maximumBytes: Int64, directory: URL) async throws -> DownloadedImage {
        try await ImageDownloadOperation(allowedDomains: allowedDomains).run(request, maximumBytes: maximumBytes, directory: directory)
    }
}

/// Streams bytes directly to disk and enforces the cap even when Content-Length is
/// missing or misleading. The delegate queue is serial; cancellation is lock-protected.
private final class ImageDownloadOperation: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let allowedDomains: Set<String>

    init(allowedDomains: Set<String>) {
        self.allowedDomains = allowedDomains
        super.init()
    }
    private var continuation: CheckedContinuation<DownloadedImage, Error>?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var handle: FileHandle?
    private var fileURL: URL?
    private var response: HTTPURLResponse?
    private var byteCount: Int64 = 0
    private var maximumBytes: Int64 = 0
    private var finished = false
    private var cancellationRequested = false

    func run(_ request: URLRequest, maximumBytes: Int64, directory: URL) async throws -> DownloadedImage {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                start(request, maximumBytes: maximumBytes, directory: directory, continuation: continuation)
            }
        } onCancel: { self.cancel() }
    }

    private func start(_ request: URLRequest, maximumBytes: Int64, directory: URL,
                       continuation: CheckedContinuation<DownloadedImage, Error>) {
        lock.lock()
        if cancellationRequested {
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.continuation = continuation
        self.maximumBytes = maximumBytes
        let url = directory.appendingPathComponent("download-\(UUID().uuidString).tmp")
        self.fileURL = url
        do {
            guard FileManager.default.createFile(atPath: url.path, contents: nil,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else {
                throw PhotoSourceError.storageUnavailable
            }
            handle = try FileHandle(forWritingTo: url)
        } catch {
            lock.unlock()
            finish(.failure(PhotoSourceError.storageUnavailable))
            return
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 1
        configuration.timeoutIntervalForRequest = request.timeoutInterval
        configuration.timeoutIntervalForResource = request.timeoutInterval
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        let task = session.dataTask(with: request)
        self.session = session
        self.task = task
        lock.unlock()
        task.resume()
    }

    private func cancel() {
        lock.lock()
        cancellationRequested = true
        let task = task
        lock.unlock()
        task?.cancel()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(.failure(PhotoSourceError.invalidResponse))
            return
        }
        lock.lock()
        self.response = http
        let fileURL = self.fileURL
        let maximumBytes = self.maximumBytes
        let stopped = finished
        lock.unlock()
        guard !stopped else { completionHandler(.cancel); return }
        // Preserve status/headers for the source, without downloading an error page.
        if http.statusCode != 200, let fileURL {
            completionHandler(.cancel)
            finish(.success(DownloadedImage(fileURL: fileURL, response: http, byteCount: 0)))
            return
        }
        if response.expectedContentLength > maximumBytes {
            completionHandler(.cancel)
            finish(.failure(PhotoSourceError.imageTooLarge))
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        byteCount += Int64(data.count)
        if byteCount > maximumBytes {
            lock.unlock()
            finish(.failure(PhotoSourceError.imageTooLarge))
            return
        }
        do {
            try handle?.write(contentsOf: data)
            lock.unlock()
        } catch {
            lock.unlock()
            finish(.failure(PhotoSourceError.storageUnavailable))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let cancelled = cancellationRequested
        let response = self.response
        let fileURL = self.fileURL
        let byteCount = self.byteCount
        lock.unlock()
        if cancelled { finish(.failure(CancellationError())) }
        else if let error { finish(.failure(error)) }
        else if let response, let fileURL {
            finish(.success(DownloadedImage(fileURL: fileURL, response: response, byteCount: byteCount)))
        } else { finish(.failure(PhotoSourceError.invalidResponse)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              allowedDomains.contains(where: { host == $0 || host.hasSuffix("." + $0) }),
              url.user == nil, url.password == nil, url.port == nil else {
            completionHandler(nil)
            finish(.failure(PhotoSourceError.accessRestricted))
            return
        }
        completionHandler(request)
    }

    private func finish(_ result: Result<DownloadedImage, Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let continuation = self.continuation
        let handle = self.handle
        let session = self.session
        let fileURL = self.fileURL
        self.continuation = nil
        self.handle = nil
        self.session = nil
        self.task = nil
        lock.unlock()
        try? handle?.close()
        if case .failure = result, let fileURL { try? FileManager.default.removeItem(at: fileURL) }
        session?.invalidateAndCancel()
        continuation?.resume(with: result)
    }
}
