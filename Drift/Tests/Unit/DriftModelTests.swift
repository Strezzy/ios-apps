import XCTest
import UIKit
@testable import Drift

@MainActor
final class DriftModelTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("Drift-Model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testRefreshCoalescesWhileARequestIsRunning() async throws {
        let photos = try fixtures(count: 2)
        let source = ModelTestSource(photos: photos, delay: .milliseconds(90))
        let model = DriftModel(source: source, photoWriter: ImmediatePhotoWriter(), preferences: nil, preloadingEnabled: false)
        model.start()
        model.next()
        model.next()
        try await waitUntil { model.current != nil }
        let count = await source.requestCount
        XCTAssertEqual(count, 1)
        XCTAssertEqual(model.current?.id, photos[0].id)
        XCTAssertFalse(model.isLoading)
    }

    func testSavePinsTheDisplayedOriginalAcrossRefreshAndCacheClear() async throws {
        let photos = try fixtures(count: 2)
        let source = ModelTestSource(photos: photos)
        let writer = BlockingPhotoWriter()
        let model = DriftModel(source: source, photoWriter: writer, preferences: nil, preloadingEnabled: false)
        model.start()
        try await waitUntil { model.current?.id == photos[0].id }
        model.save()
        for _ in 0..<100 {
            if await writer.capturedID != nil { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(model.isSaving)
        model.next()
        try await waitUntil { model.current?.id == photos[1].id }
        model.finishTransition()
        model.clearTemporaryImages()
        XCTAssertTrue(FileManager.default.fileExists(atPath: photos[0].fileURL.path), "Saving photo must remain pinned")
        let capturedID = await writer.capturedID
        let capturedURL = await writer.capturedURL
        XCTAssertEqual(capturedID, photos[0].id)
        XCTAssertEqual(capturedURL, photos[0].fileURL)
        await writer.complete()
        try await waitUntil { !model.isSaving }
        XCTAssertFalse(model.hasSavedCurrent, "A newer displayed photo has not been saved")
        XCTAssertEqual(model.notice?.kind, .saved)
        XCTAssertEqual(model.saveID, 0, "Do not animate success on a different photo")
        try await waitUntil { !FileManager.default.fileExists(atPath: photos[0].fileURL.path) }
    }

    func testDeniedPhotoPermissionRestoresControlsWithoutLosingImage() async throws {
        let photos = try fixtures(count: 1)
        let model = DriftModel(source: ModelTestSource(photos: photos), photoWriter: DeniedPhotoWriter(),
                               preferences: nil, preloadingEnabled: false)
        model.start()
        try await waitUntil { model.current != nil }
        model.save()
        try await waitUntil { model.notice?.opensSettings == true }
        XCTAssertFalse(model.isSaving)
        XCTAssertFalse(model.hasSavedCurrent)
        XCTAssertEqual(model.current?.fileURL, photos[0].fileURL)
        XCTAssertEqual(model.saveID, 0)
    }

    func testSuccessfulSaveDoesNotCreateDuplicatePhotosOnSecondTap() async throws {
        let writer = CountingPhotoWriter()
        let model = DriftModel(source: ModelTestSource(photos: try fixtures(count: 1)),
                               photoWriter: writer, preferences: nil, preloadingEnabled: false)
        model.start()
        try await waitUntil { model.current != nil }
        model.save()
        try await waitUntil { model.hasSavedCurrent }
        model.save()
        let count = await writer.count
        XCTAssertEqual(count, 1)
        XCTAssertEqual(model.saveID, 1)
    }

    func testBackgroundCancelsLoadingAndForegroundCanRecover() async throws {
        let source = ModelTestSource(photos: try fixtures(count: 2), delay: .milliseconds(120))
        let model = DriftModel(source: source, photoWriter: ImmediatePhotoWriter(), preferences: nil, preloadingEnabled: false)
        model.start()
        try await Task.sleep(for: .milliseconds(15))
        model.setActive(false)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNil(model.current)
        XCTAssertNil(model.notice)
        XCTAssertFalse(model.isLoading)
        model.setActive(true)
        try await waitUntil { model.current != nil }
        XCTAssertTrue(model.isActive)
        XCTAssertFalse(model.isLoading)
    }

    func testBackAndForwardUseSessionHistoryWithoutNetwork() async throws {
        let photos = try fixtures(count: 3)
        let source = ModelTestSource(photos: photos)
        let model = DriftModel(source: source, photoWriter: ImmediatePhotoWriter(), preferences: nil, preloadingEnabled: false)
        model.start()
        try await waitUntil { model.current?.id == photos[0].id }
        model.next()
        try await waitUntil { model.current?.id == photos[1].id }
        XCTAssertTrue(model.canGoBack)
        model.back()
        XCTAssertEqual(model.current?.id, photos[0].id)
        XCTAssertFalse(model.canGoBack)
        model.next()
        XCTAssertEqual(model.current?.id, photos[1].id)
        let count = await source.requestCount
        XCTAssertEqual(count, 2)
    }

    func testSourceSelectionPersistsAndKeepsAtLeastOneSource() throws {
        let suite = "Drift-SourcePreferences-\(UUID().uuidString)"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let source = ModelTestSource(photos: try fixtures(count: 1))
        let model = DriftModel(source: source, photoWriter: ImmediatePhotoWriter(),
                               preferences: preferences, preloadingEnabled: false)
        XCTAssertEqual(model.enabledHosts, [.imgur])
        model.setHost(.freeimage, enabled: true)
        model.setHost(.imgur, enabled: false)
        XCTAssertEqual(model.enabledHosts, [.freeimage])
        model.setHost(.freeimage, enabled: false)
        XCTAssertEqual(model.enabledHosts, [.freeimage], "Keep a usable selection")
        let restored = DriftModel(source: source, photoWriter: ImmediatePhotoWriter(),
                                  preferences: preferences, preloadingEnabled: false)
        XCTAssertEqual(restored.enabledHosts, [.freeimage])
    }

    func testChangingSourcesKeepsDisplayedPhotoUntilReplacementSucceeds() async throws {
        let original = try XCTUnwrap(fixtures(count: 1).first)
        let replacement = try XCTUnwrap(fixtures(count: 1, host: .freeimage).first)
        let source = SelectingHostTestSource(photos: [.imgur: original, .freeimage: replacement])
        let model = DriftModel(source: source, photoWriter: ImmediatePhotoWriter(),
                               preferences: nil, preloadingEnabled: false)
        model.start()
        try await waitUntil { model.current?.id == original.id }
        model.setHost(.freeimage, enabled: true)
        model.setHost(.imgur, enabled: false)
        XCTAssertEqual(model.current?.host, .imgur, "Attribution remains with the displayed image")
        model.next()
        XCTAssertEqual(model.current?.id, original.id)
        XCTAssertTrue(model.isLoading)
        try await waitUntil { model.current?.id == replacement.id }
        XCTAssertEqual(model.current?.host, .freeimage)
        let requests = await source.requestedHosts
        XCTAssertEqual(requests, [.imgur, .freeimage])
    }

    func testChangingSourcesCancelsAnOldInFlightSelection() async throws {
        let original = try XCTUnwrap(fixtures(count: 1).first)
        let replacement = try XCTUnwrap(fixtures(count: 1, host: .freeimage).first)
        let source = SelectingHostTestSource(photos: [.imgur: original, .freeimage: replacement])
        let model = DriftModel(source: source, photoWriter: ImmediatePhotoWriter(),
                               preferences: nil, preloadingEnabled: false)
        model.start()
        try await Task.sleep(for: .milliseconds(10))
        model.setHost(.freeimage, enabled: true)
        model.setHost(.imgur, enabled: false)
        try await waitUntil { model.current != nil }
        XCTAssertEqual(model.current?.host, .freeimage)
        XCTAssertFalse(model.isLoading)
        XCTAssertNil(model.notice)
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for model state", file: file, line: line)
        throw TestFailure.timeout
    }

    private func fixtures(count: Int, host: ImageHost = .imgur) throws -> [DriftPhoto] {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30))
        let image = renderer.image { context in
            UIColor.cyan.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        }
        let data = image.pngData()!
        return try (0..<count).map { index in
            let file = directory.appendingPathComponent("\(host.rawValue)-sample-\(index).png")
            try data.write(to: file)
            return DriftPhoto(id: "\(host.rawValue):test-\(index)", sourceURL: URL(string: "https://i.imgur.com/A\(String(format: "%04d", index)).png")!,
                              fileURL: file, preview: image, pixelWidth: 20, pixelHeight: 30,
                              byteCount: Int64(data.count), typeIdentifier: "public.png", isAnimated: false, host: host)
        }
    }

    private enum TestFailure: Error { case timeout }
}

private actor SelectingHostTestSource: PhotoSource {
    let photos: [ImageHost: DriftPhoto]
    private(set) var requestedHosts: [ImageHost] = []
    init(photos: [ImageHost: DriftPhoto]) { self.photos = photos }
    func next(excluding: Set<String>) async throws -> DriftPhoto {
        try await next(excluding: excluding, enabledHosts: [.imgur])
    }
    func next(excluding: Set<String>, enabledHosts: Set<ImageHost>) async throws -> DriftPhoto {
        guard let host = ImageHost.allCases.first(where: { enabledHosts.contains($0) && photos[$0] != nil }),
              let photo = photos[host] else { throw PhotoSourceError.unavailable }
        requestedHosts.append(host)
        try await Task.sleep(for: .milliseconds(80))
        try Task.checkCancellation()
        return photo
    }
    func photo(at url: URL) async throws -> DriftPhoto { try await next(excluding: []) }
    func removeCachedPhoto(_ photo: DriftPhoto) async { }
    func clearCache(keeping: Set<URL>) async { }
}

private actor ModelTestSource: PhotoSource {
    let photos: [DriftPhoto]
    let delay: Duration
    private(set) var requestCount = 0

    init(photos: [DriftPhoto], delay: Duration = .zero) { self.photos = photos; self.delay = delay }

    func next(excluding: Set<String>) async throws -> DriftPhoto {
        let index = requestCount % photos.count
        requestCount += 1
        try await Task.sleep(for: delay)
        try Task.checkCancellation()
        return photos[index]
    }
    func photo(at url: URL) async throws -> DriftPhoto { try await next(excluding: []) }
    func removeCachedPhoto(_ photo: DriftPhoto) async { try? FileManager.default.removeItem(at: photo.fileURL) }
    func clearCache(keeping: Set<URL>) async { }
}

private struct ImmediatePhotoWriter: PhotoWriting { func save(_ photo: DriftPhoto) async throws { } }
private struct DeniedPhotoWriter: PhotoWriting {
    func save(_ photo: DriftPhoto) async throws { throw PhotoLibraryError.permissionDenied }
}
private actor CountingPhotoWriter: PhotoWriting {
    private(set) var count = 0
    func save(_ photo: DriftPhoto) async throws { count += 1 }
}
private actor BlockingPhotoWriter: PhotoWriting {
    private(set) var capturedID: String?
    private(set) var capturedURL: URL?
    private var continuation: CheckedContinuation<Void, Error>?
    func save(_ photo: DriftPhoto) async throws {
        capturedID = photo.id
        capturedURL = photo.fileURL
        try await withCheckedThrowingContinuation { (pending: CheckedContinuation<Void, Error>) in
            continuation = pending
        }
    }
    func complete() { continuation?.resume(); continuation = nil }
}
