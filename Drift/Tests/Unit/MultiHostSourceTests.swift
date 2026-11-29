import Foundation
import UIKit
import XCTest
@testable import Drift

final class MultiHostSourceTests: XCTestCase {
    func testImgBBUsesFullImageInsteadOfDifferentOpenGraphThumbnail() {
        let html = """
        <meta property="og:image" content="https://i.ibb.co/Sv7C2vN/upload-image.jpg">
        <img src="https://i.ibb.co/4NgrcNW/upload-image.jpg" width="1461" height="653" data-load="full">
        <a data-pagination="next" href="https://kiyae.imgbb.com/?page=2&amp;seek=Sc5KWT0">Next</a>
        """
        let links = HostPageParser.parse(html, baseURL: URL(string: "https://ibb.co/3hYZwh1")!, host: .imgbb)
        XCTAssertEqual(links.originals.map(\.absoluteString), ["https://i.ibb.co/4NgrcNW/upload-image.jpg"])
        XCTAssertEqual(links.nextPages.first?.query, "page=2&seek=Sc5KWT0")
    }

    func testPostimagesUsesOriginalDownloadInsteadOfPreview() {
        let html = """
        <meta property="og:image" content="https://i.postimg.cc/XqtySGbz/image.webp">
        <a href="https://i.postimg.cc/gc2yh8Bm/image.webp?dl=1" id="download">1920 × 1080</a>
        """
        let links = HostPageParser.parse(html, baseURL: URL(string: "https://postimg.cc/9wtfyfzd")!, host: .postimages)
        XCTAssertEqual(links.originals.map(\.absoluteString), ["https://i.postimg.cc/gc2yh8Bm/image.webp"])
    }

    func testEmbeddedGalleryObjectKeepsOriginalAndIgnoresMedium() throws {
        let object: [String: Any] = ["image": ["url": "https://iili.io/AbC1234.jpg"],
                                    "medium": ["url": "https://iili.io/AbC1234.md.jpg"],
                                    "url_viewer": "https://freeimage.host/i/AbC1234"]
        let data = try JSONSerialization.data(withJSONObject: object)
        let encoded = String(decoding: data, as: UTF8.self).addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let html = "<div data-object='\(encoded)'><img src='https://iili.io/AbC1234.md.jpg'></div>"
        let links = HostPageParser.parse(html, baseURL: ImageHost.freeimage.homeURL, host: .freeimage)
        XCTAssertEqual(links.originals.map(\.absoluteString), ["https://iili.io/AbC1234.jpg"])
        XCTAssertEqual(links.viewers.count, 1)
    }

    func testImageBinIndexResolvesExtensionlessOriginals() {
        let html = "<a href='/v/9pQcP2yh6u'><img src='https://ibin.co/w512/9pQcP2yh6u'></a>"
        let links = HostPageParser.parse(html, baseURL: ImageHost.imagebin.homeURL, host: .imagebin)
        XCTAssertEqual(links.originals.map(\.absoluteString), ["https://ibin.co/9pQcP2yh6u"])
    }

    func testPublicSitemapExtractsOriginalsAndGzipDocuments() {
        let xml = """
        <urlset><url><loc>https://yourimageshare.com/ib/SfFdZmEG5y</loc>
        <image:image><image:loc>https://yourimageshare.com/img/SfFdZmEG5y/image.webp</image:loc></image:image>
        </url></urlset>
        """
        let links = HostPageParser.sitemapLinks(xml, host: .yourimageshare)
        XCTAssertEqual(links.originals.map(\.absoluteString), ["https://yourimageshare.com/img/SfFdZmEG5y/image.webp"])
        XCTAssertEqual(links.viewers.count, 1)
        let index = HostPageParser.sitemapLinks("<sitemapindex><sitemap><loc>https://yourimageshare.com/items-sitemap-0.xml.gz</loc></sitemap></sitemapindex>", host: .yourimageshare)
        XCTAssertEqual(index.nextPages.count, 1)
    }

    func testImgPuppyOriginalLinkWinsOverMediumPreviewAndBareDownloadWorks() {
        let html = """
        <img data-load="full" src="https://www.imgpuppy.com/images/2015/11/20/WOFABfr.md.png">
        <a download href="https://www.imgpuppy.com/images/2015/11/20/WOFABfr.png">Download</a>
        """
        let links = HostPageParser.parse(html, baseURL: ImageHost.imgpuppy.homeURL, host: .imgpuppy)
        XCTAssertEqual(links.originals.map(\.absoluteString), ["https://www.imgpuppy.com/images/2015/11/20/WOFABfr.png"])
    }

    func testImgboxAndImageBamMainImageMarkup() {
        let box = HostPageParser.parse("<img id='img' src='https://images2.imgbox.com/aa/bb/AbC12345_o.jpg'>", baseURL: ImageHost.imgbox.homeURL, host: .imgbox)
        XCTAssertEqual(box.originals.count, 1)
        let bam = HostPageParser.parse("<img src='https://images4.imagebam.com/aa/bb/cc/AbC1234.jpg'><img src='https://thumbs4.imagebam.com/aa/thumb.jpg'>", baseURL: ImageHost.imagebam.homeURL, host: .imagebam)
        XCTAssertEqual(bam.originals.count, 1)
        XCTAssertEqual(bam.originals.first?.host, "images4.imagebam.com")
    }

    func testImgurViewerLengthsMatchSupportedOriginalIdentifiers() {
        XCTAssertTrue(ImageHost.imgur.isViewerURL(URL(string: "https://imgur.com/AbC12")!))
        XCTAssertTrue(ImageHost.imgur.isViewerURL(URL(string: "https://imgur.com/AbC1234")!))
        XCTAssertFalse(ImageHost.imgur.isViewerURL(URL(string: "https://imgur.com/AbC123")!))
    }

    func testForeignDomainsAndIconsAreNotImageCandidates() {
        XCTAssertFalse(ImageHost.imgbb.allows(URL(string: "https://i.ibb.co.attacker.example/picture.jpg")!))
        XCTAssertFalse(ImageHost.imgpuppy.isMediaURL(URL(string: "https://www.imgpuppy.com/images/logo.png")!))
        let links = HostPageParser.parse("<img data-load='full' src='https://other.example/image.jpg'><img data-load='full' src='https://i.ibb.co/id/file.svg'>", baseURL: ImageHost.imgbb.homeURL, host: .imgbb)
        XCTAssertTrue(links.originals.isEmpty)
    }

    func testGzipSitemapDecompressionIsBounded() throws {
        let data = Data(base64Encoded: "H4sIAAAAAAACA7MpLcopTi2xK07MLchJtdGHcgFxISAIFwAAAA==")!
        XCTAssertEqual(String(decoding: try BoundedGzip.decoded(data), as: UTF8.self), "<urlset>sample</urlset>")
        XCTAssertThrowsError(try BoundedGzip.decoded(data, maximumBytes: 10))
        XCTAssertThrowsError(try BoundedGzip.decoded(data.prefix(12)))
    }

    func testFailedSourceFallsBackWithoutContactingDisabledSources() async throws {
        let failing = RouterStub(host: .imgbb, mode: .failure(.unavailable))
        let successful = RouterStub(host: .imagebin, mode: .photo(delay: 10_000_000, ignoreCancellation: false))
        let disabled = RouterStub(host: .postimages, mode: .failure(.invalidResponse))
        let source = MultiHostPhotoSource(providers: [.imgbb: failing, .imagebin: successful, .postimages: disabled], maximumAttempts: 2)
        let photo = try await source.next(excluding: [], enabledHosts: [.imgbb, .imagebin])
        XCTAssertEqual(photo.host, .imagebin)
        let forbiddenCalls = await disabled.calls
        let failedCalls = await failing.calls
        XCTAssertEqual(forbiddenCalls, 0)
        XCTAssertEqual(failedCalls, 1)
        await source.removeCachedPhoto(photo)
    }

    func testOneHostsConnectionLossDoesNotCancelAnotherHostsSuccess() async throws {
        let offline = RouterStub(host: .imgbb, mode: .failure(.offline))
        let working = RouterStub(host: .imagebin, mode: .photo(delay: 10_000_000, ignoreCancellation: false))
        let source = MultiHostPhotoSource(providers: [.imgbb: offline, .imagebin: working], maximumAttempts: 2)
        let photo = try await source.next(excluding: [], enabledHosts: [.imgbb, .imagebin])
        XCTAssertEqual(photo.host, .imagebin)
        await source.removeCachedPhoto(photo)
    }

    func testRateLimitCooldownIsIsolatedToItsHost() async throws {
        let blocked = RouterStub(host: .imgbb, mode: .failure(.rateLimited(until: Date().addingTimeInterval(120))))
        let working = RouterStub(host: .imagebin, mode: .photo(delay: 10_000_000, ignoreCancellation: false))
        let source = MultiHostPhotoSource(providers: [.imgbb: blocked, .imagebin: working], maximumAttempts: 2)
        for _ in 0..<2 {
            let photo = try await source.next(excluding: [], enabledHosts: [.imgbb, .imagebin])
            await source.removeCachedPhoto(photo)
        }
        let blockedCalls = await blocked.calls
        XCTAssertEqual(blockedCalls, 1, "An unrelated host must continue serving during another host's cooldown")
    }

    func testLegacyRateLimitIsSharedAcrossSourceSelectionAndManualLoads() async throws {
        let until = Date().addingTimeInterval(120)
        let legacy = RouterStub(host: .imgur, mode: .failure(.rateLimited(until: until)))
        let freshImgur = RouterStub(host: .imgur, mode: .photo(delay: 1, ignoreCancellation: false))
        let working = RouterStub(host: .imagebin, mode: .photo(delay: 1, ignoreCancellation: false))
        let source = MultiHostPhotoSource(providers: [.imgur: freshImgur, .imagebin: working], legacyImgur: legacy, maximumAttempts: 2)
        do { _ = try await source.next(excluding: [], enabledHosts: [.imgur]); XCTFail("Expected the Imgur cooldown") }
        catch let error as PhotoSourceError { XCTAssertEqual(error, .rateLimited(until: until)) }
        let photo = try await source.next(excluding: [], enabledHosts: [.imgur, .imagebin])
        XCTAssertEqual(photo.host, .imagebin)
        await source.removeCachedPhoto(photo)
        do { _ = try await source.photo(at: URL(string: "https://i.imgur.com/AbC12.jpg")!); XCTFail("Manual opening must respect the same cooldown") }
        catch let error as PhotoSourceError { XCTAssertEqual(error, .rateLimited(until: until)) }
        let freshCalls = await freshImgur.calls
        let legacyCalls = await legacy.calls
        XCTAssertEqual(freshCalls, 0)
        XCTAssertEqual(legacyCalls, 1)
    }

    func testMixedSourceRateLimitAlsoBlocksTheLegacyImgurRoute() async throws {
        let until = Date().addingTimeInterval(120)
        let legacy = RouterStub(host: .imgur, mode: .photo(delay: 1, ignoreCancellation: false))
        let mixedImgur = RouterStub(host: .imgur, mode: .failure(.rateLimited(until: until)))
        let unavailable = RouterStub(host: .imagebin, mode: .failure(.unavailable))
        let source = MultiHostPhotoSource(providers: [.imgur: mixedImgur, .imagebin: unavailable], legacyImgur: legacy, maximumAttempts: 2)
        do { _ = try await source.next(excluding: [], enabledHosts: [.imgur, .imagebin]); XCTFail("Both mixed providers should fail") }
        catch is PhotoSourceError { }
        do { _ = try await source.next(excluding: [], enabledHosts: [.imgur]); XCTFail("Changing source selection cannot reset a server cooldown") }
        catch let error as PhotoSourceError { XCTAssertEqual(error, .rateLimited(until: until)) }
        let legacyCalls = await legacy.calls
        XCTAssertEqual(legacyCalls, 0)
    }

    func testManualLoadRateLimitIsSharedWithRandomDiscovery() async throws {
        let until = Date().addingTimeInterval(120)
        let blocked = RouterStub(host: .imgbb, mode: .failure(.rateLimited(until: until)))
        let working = RouterStub(host: .imagebin, mode: .photo(delay: 1, ignoreCancellation: false))
        let source = MultiHostPhotoSource(providers: [.imgbb: blocked, .imagebin: working], maximumAttempts: 2)
        do { _ = try await source.photo(at: URL(string: "https://ibb.co/AbC1234")!); XCTFail("Expected a rate limit") }
        catch let error as PhotoSourceError { XCTAssertEqual(error, .rateLimited(until: until)) }
        let photo = try await source.next(excluding: [], enabledHosts: [.imgbb, .imagebin])
        XCTAssertEqual(photo.host, .imagebin)
        await source.removeCachedPhoto(photo)
        let calls = await blocked.calls
        XCTAssertEqual(calls, 1)
    }

    func testWinnerCancelsSlowHostAndCleansLateOriginal() async throws {
        let fast = RouterStub(host: .freeimage, mode: .photo(delay: 30_000_000, ignoreCancellation: false))
        let slow = RouterStub(host: .imagebin, mode: .photo(delay: 5_000_000_000, ignoreCancellation: true))
        let source = MultiHostPhotoSource(providers: [.freeimage: fast, .imagebin: slow], maximumAttempts: 2)
        let start = Date()
        let photo = try await source.next(excluding: [], enabledHosts: [.freeimage, .imagebin])
        XCTAssertEqual(photo.host, .freeimage)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        let cancelled = await slow.cancelled
        let discarded = await slow.discarded
        XCTAssertTrue(cancelled)
        XCTAssertEqual(discarded, 1, "A loser that finishes after cancellation must remove its original")
        await source.removeCachedPhoto(photo)
    }

    func testCancelledSearchDoesNotReturnAnImage() async throws {
        let started = expectation(description: "Host attempt started")
        let slow = RouterStub(host: .imagebin, mode: .photo(delay: 5_000_000_000, ignoreCancellation: true), onStart: { started.fulfill() })
        let source = MultiHostPhotoSource(providers: [.imagebin: slow], maximumAttempts: 1)
        let task = Task { try await source.next(excluding: [], enabledHosts: [.imagebin]) }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled requests must not replace the current photo") }
        catch is CancellationError { }
        let discarded = await slow.discarded
        XCTAssertEqual(discarded, 1)
    }
}

private actor RouterStub: PhotoSource {
    enum Mode: Sendable { case failure(PhotoSourceError), photo(delay: UInt64, ignoreCancellation: Bool) }
    let host: ImageHost
    let mode: Mode
    let onStart: @Sendable () -> Void
    private(set) var calls = 0
    private(set) var cancelled = false
    private(set) var discarded = 0

    init(host: ImageHost, mode: Mode, onStart: @escaping @Sendable () -> Void = {}) {
        self.host = host; self.mode = mode; self.onStart = onStart
    }

    func next(excluding: Set<String>) async throws -> DriftPhoto {
        calls += 1
        onStart()
        switch mode {
        case .failure(let error): throw error
        case .photo(let delay, let ignoreCancellation):
            do { try await Task.sleep(nanoseconds: delay) }
            catch { cancelled = true; if !ignoreCancellation { throw error } }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("DriftRouterTest-\(UUID().uuidString).png")
            try Data([1, 2, 3]).write(to: file)
            return DriftPhoto(id: host.rawValue + ":" + UUID().uuidString, sourceURL: host.homeURL,
                              fileURL: file, preview: UIImage(), pixelWidth: 1, pixelHeight: 1,
                              byteCount: 3, typeIdentifier: "public.png", isAnimated: false, host: host)
        }
    }
    func photo(at url: URL) async throws -> DriftPhoto { try await next(excluding: []) }
    func removeCachedPhoto(_ photo: DriftPhoto) async { discarded += 1; try? FileManager.default.removeItem(at: photo.fileURL) }
    func clearCache(keeping: Set<URL>) async { }
}
