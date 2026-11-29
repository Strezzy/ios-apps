import Foundation
import UIKit
import XCTest
@testable import Drift

final class SourceTests: XCTestCase {
    private var directories: [URL] = []
    private let imageURL = URL(string: "https://i.imgur.com/AbC12.jpg")!

    override func tearDown() {
        directories.forEach { try? FileManager.default.removeItem(at: $0) }
        directories = []
        super.tearDown()
    }

    func testRateLimitPreventsAnotherNetworkRequestUntilRetryAfter() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = TestSourceClock(date: start)
        let transport = StubImageTransport([.http(status: 429, mime: "text/plain", headers: ["Retry-After": "120"], body: Data())])
        let source = makeSource(transport, clock: clock)

        for _ in 0..<2 {
            do {
                _ = try await source.next(excluding: [])
                XCTFail("A rate-limited request must fail.")
            } catch let error as PhotoSourceError {
                XCTAssertEqual(error, .rateLimited(until: start.addingTimeInterval(120)))
            }
        }
        let requestCount = await transport.requestCount
        XCTAssertEqual(requestCount, 1, "Cooldown must be shared by all subsequent searches.")
    }

    func testHTTPDateRetryAfterIsHonored() {
        let start = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(RandomImgurSource.retryDate("Thu, 01 Jan 1970 00:02:00 GMT", now: start), start.addingTimeInterval(120))
        XCTAssertEqual(RandomImgurSource.retryDate("not a date", now: start), start.addingTimeInterval(60))
    }

    func testRemovedImageRedirectIsNotAcceptedAsAPhoto() async throws {
        let transport = StubImageTransport([
            .http(status: 200, mime: "image/png", body: png(), url: URL(string: "https://i.imgur.com/removed.png")!)
        ])
        let source = makeSource(transport)
        do {
            _ = try await source.photo(at: imageURL)
            XCTFail("The missing-image placeholder must not be shown.")
        } catch let error as PhotoSourceError { XCTAssertEqual(error, .unavailable) }
    }

    func testLegacyPlaceholderHeaderIsSkippedEvenWithHTTP200() async throws {
        let header: [UInt8] = [
            0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
            0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0xa1, 0x00, 0x00, 0x00, 0x51,
            0x01, 0x03, 0x00, 0x00, 0x00, 0x80, 0x0d, 0x54,
            0xec, 0x00, 0x00, 0x00, 0x06, 0x50, 0x4c, 0x54, 0x45
        ]
        let transport = StubImageTransport([.http(status: 200, mime: "image/png", body: Data(header))])
        let source = makeSource(transport)
        do {
            _ = try await source.photo(at: imageURL)
            XCTFail("The legacy placeholder must not be shown.")
        } catch let error as PhotoSourceError { XCTAssertEqual(error, .unavailable) }
    }

    func testCancellationStopsAnActiveRequest() async throws {
        let transport = StubImageTransport([.waitForCancellation])
        let source = makeSource(transport)
        let search = Task { try await source.next(excluding: []) }
        await transport.waitUntilStarted()
        search.cancel()
        do {
            _ = try await search.value
            XCTFail("A cancelled search must not return an image.")
        } catch is CancellationError { }
        let requestCount = await transport.requestCount
        XCTAssertEqual(requestCount, 1)
    }

    func testHTMLResponseCannotMasqueradeAsAnImage() async throws {
        let transport = StubImageTransport([.http(status: 200, mime: "text/html", body: png())])
        let source = makeSource(transport)
        do {
            _ = try await source.photo(at: imageURL)
            XCTFail("The MIME type must be validated.")
        } catch let error as PhotoSourceError { XCTAssertEqual(error, .unsupportedImage) }
    }

    func testOriginalBytesArePreservedWhilePreviewIsDownsampled() async throws {
        let original = png(width: 96, height: 64)
        let transport = StubImageTransport([.http(status: 200, mime: "image/png", body: original)])
        var configuration = testConfiguration()
        configuration.previewMaximumEdge = 32
        let source = makeSource(transport, configuration: configuration)
        let photo = try await source.photo(at: imageURL)

        XCTAssertEqual(try Data(contentsOf: photo.fileURL), original, "Saving must use the original response, not a recompressed preview.")
        XCTAssertEqual(photo.byteCount, Int64(original.count))
        XCTAssertEqual(photo.pixelWidth, 96)
        XCTAssertEqual(photo.pixelHeight, 64)
        XCTAssertEqual(photo.typeIdentifier, "public.png")
        XCTAssertLessThanOrEqual(photo.preview.cgImage!.width, 32)
        XCTAssertTrue(photo.filename.hasSuffix(".png"), "The actual type wins over the candidate's .jpg extension.")
    }

    func testLoadingSameIdentifierTwiceUsesDifferentFiles() async throws {
        let body = png()
        let transport = StubImageTransport([
            .http(status: 200, mime: "image/png", body: body),
            .http(status: 200, mime: "image/png", body: body)
        ])
        let source = makeSource(transport)
        let first = try await source.photo(at: imageURL)
        let second = try await source.photo(at: imageURL)
        XCTAssertEqual(first.id, second.id)
        XCTAssertNotEqual(first.fileURL, second.fileURL)
        await source.removeCachedPhoto(first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.fileURL.path))
    }

    func testOriginalAndThumbnailURLValidation() async throws {
        let transport = StubImageTransport([])
        let source = makeSource(transport)
        let invalid = [
            "http://i.imgur.com/AbC12.jpg", "https://example.com/AbC12.jpg",
            "https://i.imgur.com/AbC12h.jpg", "https://i.imgur.com/AbC1234h.jpg",
            "https://i.imgur.com/AbC12.jpg?width=100", "https://i.imgur.com/AbC12.jpg#fragment",
            "https://user@i.imgur.com/AbC12.jpg", "https://i.imgur.com:443/AbC12.jpg",
            "https://i.imgur.com/AbC12.mp4", "https://i.imgur.com/folder/AbC12.jpg"
        ]
        for string in invalid {
            do {
                _ = try await source.photo(at: URL(string: string)!)
                XCTFail("Invalid direct URL accepted: \(string)")
            } catch let error as PhotoSourceError { XCTAssertEqual(error, .invalidURL) }
        }
        let requestCount = await transport.requestCount
        XCTAssertEqual(requestCount, 0)
        XCTAssertEqual(try RandomImgurSource.validatedURL(URL(string: "https://i.imgur.com/AbC1234.png")!).id, "AbC1234")
    }

    func testAccessRestrictionDoesNotTriggerMoreCandidates() async throws {
        let transport = StubImageTransport([.http(status: 403, mime: "text/html", body: Data())])
        var configuration = testConfiguration()
        configuration.maximumAttempts = 10
        let source = makeSource(transport, configuration: configuration)
        do {
            _ = try await source.next(excluding: [])
            XCTFail("Access restrictions must stop immediately.")
        } catch let error as PhotoSourceError { XCTAssertEqual(error, .accessRestricted) }
        let requestCount = await transport.requestCount
        XCTAssertEqual(requestCount, 1)
    }

    func testCacheCleanupKeepsExplicitlyPinnedOriginal() async throws {
        let body = png()
        let transport = StubImageTransport([
            .http(status: 200, mime: "image/png", body: body),
            .http(status: 200, mime: "image/png", body: body)
        ])
        let source = makeSource(transport)
        let first = try await source.photo(at: imageURL)
        let second = try await source.photo(at: imageURL)
        await source.clearCache(keeping: [first.fileURL])
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.fileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.fileURL.path))
    }

    private func makeSource(_ transport: StubImageTransport,
                            clock: any SourceClock = TestSourceClock(date: Date(timeIntervalSince1970: 1_800_000_000)),
                            configuration: SourceConfiguration? = nil) -> RandomImgurSource {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DriftTests-\(UUID().uuidString)")
        directories.append(directory)
        return RandomImgurSource(configuration: configuration ?? testConfiguration(), transport: transport,
                                 clock: clock, cacheDirectory: directory, identifierGenerator: { "AbC12" })
    }

    private func testConfiguration() -> SourceConfiguration {
        var result = SourceConfiguration()
        result.maximumAttempts = 1
        result.requestSpacing = 0
        return result
    }

    private func png(width: Int = 48, height: Int = 32) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: CGFloat(width), height: CGFloat(height)), format: format)
        return renderer.pngData { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            UIColor.systemIndigo.setFill()
            context.fill(CGRect(x: 0, y: 0, width: CGFloat(width / 2), height: CGFloat(height)))
        }
    }
}

private final class TestSourceClock: SourceClock, @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date

    init(date: Date) { self.date = date }

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return date
    }

    func sleep(seconds: TimeInterval) async throws {
        try Task.checkCancellation()
        advance(seconds)
    }

    private func advance(_ seconds: TimeInterval) {
        lock.lock()
        date = date.addingTimeInterval(seconds)
        lock.unlock()
    }
}

private actor StubImageTransport: ImageDownloadTransport {
    enum Stub: Sendable {
        case http(status: Int, mime: String, headers: [String: String] = [:], body: Data, url: URL? = nil)
        case waitForCancellation
    }

    private var stubs: [Stub]
    private var startedWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var requestCount = 0

    init(_ stubs: [Stub]) { self.stubs = stubs }

    func waitUntilStarted() async {
        if requestCount > 0 { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            startedWaiters.append(continuation)
        }
    }

    func download(_ request: URLRequest, maximumBytes: Int64, directory: URL) async throws -> DownloadedImage {
        requestCount += 1
        startedWaiters.forEach { $0.resume() }
        startedWaiters = []
        guard !stubs.isEmpty else { throw PhotoSourceError.unavailable }
        let stub = stubs.removeFirst()
        switch stub {
        case .waitForCancellation:
            try await Task.sleep(nanoseconds: 30_000_000_000)
            throw PhotoSourceError.unavailable
        case let .http(status, mime, headers, body, url):
            var headers = headers
            headers["Content-Type"] = mime
            let response = HTTPURLResponse(url: url ?? request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            guard Int64(body.count) <= maximumBytes else { throw PhotoSourceError.imageTooLarge }
            let fileURL = directory.appendingPathComponent(UUID().uuidString)
            try body.write(to: fileURL)
            return DownloadedImage(fileURL: fileURL, response: response, byteCount: Int64(body.count))
        }
    }
}
