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

    var filename: String {
        let fileExtension = UTType(typeIdentifier)?.preferredFilenameExtension ?? "img"
        return "Drift-\(id).\(fileExtension)"
    }

    var dimensionsText: String { "\(pixelWidth) × \(pixelHeight)" }
}

protocol PhotoSource: Sendable {
    func next(excluding: Set<String>) async throws -> DriftPhoto
    func photo(at url: URL) async throws -> DriftPhoto
    func removeCachedPhoto(_ photo: DriftPhoto) async
    func clearCache(keeping: Set<URL>) async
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
            return "Use a direct image link from i.imgur.com."
        case .unavailable:
            return "No image found this time. Try again."
        case .offline:
            return "You’re offline. Your current image is still here."
        case .accessRestricted:
            return "Imgur isn’t allowing this connection right now."
        case .rateLimited:
            return "Imgur asked us to pause. Try again in a little while."
        case .imageTooLarge:
            return "This image is too large to open safely."
        case .unsupportedImage:
            return "This link didn’t return a supported image."
        case .invalidResponse:
            return "Imgur returned an unreadable response."
        case .serverUnavailable:
            return "Imgur isn’t responding right now. Try again shortly."
        case .storageUnavailable:
            return "There isn’t enough available space to keep this image."
        }
    }
}
