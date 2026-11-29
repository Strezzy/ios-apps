#if DEBUG
import Foundation
import UIKit
import UniformTypeIdentifiers

// Deterministic, locally drawn artwork for XCTest only. Release builds contain
// neither this source nor the simulated Photos writer.
actor FixturePhotoSource: PhotoSource {
    private var sequence = 0
    private var failFirst: Bool
    private let directory: URL

    init(failFirst: Bool = false) {
        self.failFirst = failFirst
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Drift-UI-\(UUID().uuidString)", isDirectory: true)
    }

    func next(excluding: Set<String>) async throws -> DriftPhoto {
        try await next(excluding: excluding, enabledHosts: [.imgur])
    }

    func next(excluding: Set<String>, enabledHosts: Set<ImageHost>) async throws -> DriftPhoto {
        try Task.checkCancellation()
        try await Task.sleep(for: .milliseconds(140))
        if failFirst {
            failFirst = false
            throw PhotoSourceError.offline
        }
        let hosts = ImageHost.allCases.filter { enabledHosts.contains($0) }
        guard !hosts.isEmpty else { throw PhotoSourceError.unavailable }
        let host = hosts[sequence % hosts.count]
        sequence += 1
        let index = sequence
        let directory = directory
        return try await MainActor.run {
            try Self.render(index: index, host: host, directory: directory)
        }
    }

    func photo(at url: URL) async throws -> DriftPhoto { try await next(excluding: []) }

    func removeCachedPhoto(_ photo: DriftPhoto) async {
        guard photo.fileURL.deletingLastPathComponent() == directory else { return }
        try? FileManager.default.removeItem(at: photo.fileURL)
    }

    func clearCache(keeping: Set<URL>) async {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory,
                      includingPropertiesForKeys: nil) else { return }
        for file in files where !keeping.contains(file) { try? FileManager.default.removeItem(at: file) }
    }

    @MainActor
    private static func render(index: Int, host: ImageHost, directory: URL) throws -> DriftPhoto {
        let isWide = index % 2 == 0
        let size = isWide ? CGSize(width: 2160, height: 1440) : CGSize(width: 1440, height: 2160)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { rendererContext in
            let context = rendererContext.cgContext
            let w = size.width, h = size.height
            let warm = index % 3 == 2
            let colors: [CGColor] = warm
                ? [UIColor(red: 0.12, green: 0.08, blue: 0.21, alpha: 1).cgColor,
                   UIColor(red: 0.83, green: 0.42, blue: 0.33, alpha: 1).cgColor,
                   UIColor(red: 0.96, green: 0.76, blue: 0.54, alpha: 1).cgColor]
                : [UIColor(red: 0.015, green: 0.10, blue: 0.18, alpha: 1).cgColor,
                   UIColor(red: 0.10, green: 0.41, blue: 0.49, alpha: 1).cgColor,
                   UIColor(red: 0.71, green: 0.88, blue: 0.80, alpha: 1).cgColor]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: colors as CFArray, locations: [0, 0.62, 1])!
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: w * 0.7, y: h), options: [])

            // A quiet sun, distant cliffs and flowing water make an uncluttered
            // visual fixture whose edges reveal transition and orientation bugs.
            let sunRect = CGRect(x: w * 0.63, y: h * 0.20, width: w * 0.19, height: w * 0.19)
            context.setFillColor(UIColor(red: 0.94, green: 0.96, blue: 0.84, alpha: 0.92).cgColor)
            context.fillEllipse(in: sunRect)
            for layer in 0..<4 {
                let n = CGFloat(layer)
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 0, y: h * (0.47 + n * 0.09)))
                path.addCurve(to: CGPoint(x: w, y: h * (0.52 + n * 0.10)),
                              controlPoint1: CGPoint(x: w * 0.32, y: h * (0.24 + n * 0.13)),
                              controlPoint2: CGPoint(x: w * 0.57, y: h * (0.73 + n * 0.06)))
                path.addLine(to: CGPoint(x: w, y: h))
                path.addLine(to: CGPoint(x: 0, y: h))
                path.close()
                UIColor(red: warm ? 0.18 + n * 0.025 : 0.025 + n * 0.028,
                        green: warm ? 0.10 + n * 0.02 : 0.20 + n * 0.045,
                        blue: warm ? 0.17 + n * 0.02 : 0.24 + n * 0.035,
                        alpha: 0.82).setFill()
                path.fill()
            }
            for line in 0..<18 {
                let y = h * 0.66 + CGFloat(line) * h * 0.019
                let path = UIBezierPath()
                path.move(to: CGPoint(x: w * 0.20, y: y))
                path.addCurve(to: CGPoint(x: w * 0.82, y: y + h * 0.015),
                              controlPoint1: CGPoint(x: w * 0.38, y: y - h * 0.01),
                              controlPoint2: CGPoint(x: w * 0.57, y: y + h * 0.02))
                path.lineWidth = 1.4
                UIColor.white.withAlphaComponent(0.06).setStroke()
                path.stroke()
            }
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = host.rawValue + String(format: "-fixture-%03d", index)
        let file = directory.appendingPathComponent("\(id).png")
        let data = image.pngData()!
        try data.write(to: file, options: .atomic)
        return DriftPhoto(id: id,
                          sourceURL: URL(string: "https://i.imgur.com/D\(String(format: "%04d", index)).png")!,
                          fileURL: file, preview: image,
                          pixelWidth: Int(size.width), pixelHeight: Int(size.height),
                          byteCount: Int64(data.count), typeIdentifier: UTType.png.identifier,
                          isAnimated: false, host: host)
    }
}

struct FixturePhotoWriter: PhotoWriting {
    func save(_ photo: DriftPhoto) async throws {
        guard FileManager.default.fileExists(atPath: photo.fileURL.path) else {
            throw PhotoLibraryError.missingOriginal
        }
        try await Task.sleep(for: .milliseconds(250))
    }
}
#endif
