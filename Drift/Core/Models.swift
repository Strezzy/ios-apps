import Foundation
import UIKit
import UniformTypeIdentifiers

/// The preview is disposable. `fileURL` always points to the untouched response bytes.
struct DriftPhoto: Identifiable, @unchecked Sendable {
    let id: String
    let sourceURL: URL
    let fileURL: URL
    let preview: UIImage
    let pixelWidth: Int
    let pixelHeight: Int
    let byteCount: Int64
    let typeIdentifier: String
    let isAnimated: Bool
    let host: ImageHost

    init(id: String, sourceURL: URL, fileURL: URL, preview: UIImage,
         pixelWidth: Int, pixelHeight: Int, byteCount: Int64,
         typeIdentifier: String, isAnimated: Bool, host: ImageHost = .imgur) {
        self.id = id
        self.sourceURL = sourceURL
        self.fileURL = fileURL
        self.preview = preview
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.byteCount = byteCount
        self.typeIdentifier = typeIdentifier
        self.isAnimated = isAnimated
        self.host = host
    }

    var filename: String {
        let fileExtension = UTType(typeIdentifier)?.preferredFilenameExtension ?? "img"
        return "Drift-\(id.replacingOccurrences(of: ":", with: "-")).\(fileExtension)"
    }

    var dimensionsText: String { "\(pixelWidth) × \(pixelHeight)" }
}

protocol PhotoSource: Sendable {
    func next(excluding: Set<String>) async throws -> DriftPhoto
    func next(excluding: Set<String>, enabledHosts: Set<ImageHost>) async throws -> DriftPhoto
    func photo(at url: URL) async throws -> DriftPhoto
    func removeCachedPhoto(_ photo: DriftPhoto) async
    func clearCache(keeping: Set<URL>) async
}

extension PhotoSource {
    func next(excluding: Set<String>, enabledHosts: Set<ImageHost>) async throws -> DriftPhoto {
        try await next(excluding: excluding)
    }
}

enum PhotoSourceError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL
    case unavailable
    case offline
    case accessRestricted
    case rateLimited(until: Date)
    case imageTooLarge
    case unsupportedImage
    case invalidResponse
    case serverUnavailable
    case storageUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Use an image or viewer link from an enabled image host."
        case .unavailable:
            return "No image found this time. Try again."
        case .offline:
            return "You’re offline. Your current image is still here."
        case .accessRestricted:
            return "This image host isn’t allowing this connection right now."
        case .rateLimited:
            return "The image host asked us to pause. Try again in a little while."
        case .imageTooLarge:
            return "This image is too large to open safely."
        case .unsupportedImage:
            return "This link didn’t return a supported image."
        case .invalidResponse:
            return "The image host returned an unreadable response."
        case .serverUnavailable:
            return "The image hosts aren’t responding right now. Try again shortly."
        case .storageUnavailable:
            return "There isn’t enough available space to keep this image."
        }
    }
}
