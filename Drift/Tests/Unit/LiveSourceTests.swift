import Foundation
import XCTest
@testable import Drift

final class LiveSourceTests: XCTestCase {
    private struct Probe: @unchecked Sendable {
        let host: ImageHost
        let succeeded: Bool
        let report: [String: Any]
    }

    /// A release check of the real native parser, transport and image decoder.
    /// It records metadata only, never image content or discovered image URLs.
    func testLiveHTMLAndSitemapSourcesCanReturnAnOriginalImage() async throws {
        let hosts: [ImageHost] = [.freeimage, .imagebin, .yourimageshare, .imgbb, .postimages]
        let probes = await withTaskGroup(of: Probe.self) { group in
            var remaining = hosts
            var results: [Probe] = []
            for _ in 0..<2 {
                let host = remaining.removeFirst()
                group.addTask { await Self.probe(host) }
            }
            while let result = await group.next() {
                results.append(result)
                if !remaining.isEmpty {
                    let host = remaining.removeFirst()
                    group.addTask { await Self.probe(host) }
                }
            }
            return results
        }
        let report: [String: Any] = ["kind": "drift-live-source-probes", "schemaVersion": 1,
            "probes": probes.sorted { $0.host.rawValue < $1.host.rawValue }.map(\.report),
            "successfulHosts": probes.filter(\.succeeded).map { $0.host.rawValue }.sorted(),
            "usesImageServiceAPI": false]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "Drift-Live-Sources"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(probes.contains(where: \.succeeded), "No new source produced an image through the actual native engine; inspect the live-source report before publishing")
    }

    private static func probe(_ host: ImageHost) async -> Probe {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DriftLive-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = WebHostedPhotoSource(host: host, cacheDirectory: directory)
        let start = Date()
        do {
            // One additional candidate accommodates an ordinary removed image.
            var photo: DriftPhoto?
            for _ in 0..<2 {
                do { photo = try await source.next(excluding: []); break }
                catch let error as PhotoSourceError {
                    if error != .unavailable && error != .unsupportedImage { throw error }
                }
            }
            guard let photo else { throw PhotoSourceError.unavailable }
            defer { try? FileManager.default.removeItem(at: photo.fileURL) }
            let bytes = try Data(contentsOf: photo.fileURL)
            guard photo.host == host, photo.byteCount == Int64(bytes.count),
                  photo.pixelWidth > 0, photo.pixelHeight > 0, photo.preview.cgImage != nil else {
                throw PhotoSourceError.invalidResponse
            }
            return Probe(host: host, succeeded: true, report: ["host": host.rawValue, "result": "success",
                "pixelWidth": photo.pixelWidth, "pixelHeight": photo.pixelHeight, "bytes": photo.byteCount,
                "seconds": Date().timeIntervalSince(start), "nativeImageDecoder": true])
        } catch {
            let reason = (error as? PhotoSourceError)?.errorDescription ?? "Network or image validation failed"
            return Probe(host: host, succeeded: false, report: ["host": host.rawValue, "result": "unavailable",
                "seconds": Date().timeIntervalSince(start), "reason": reason])
        }
    }
}
