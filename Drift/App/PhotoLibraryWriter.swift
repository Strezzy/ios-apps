import Foundation
import Photos

protocol PhotoWriting: Sendable {
    func save(_ photo: DriftPhoto) async throws
}

enum PhotoLibraryError: LocalizedError, Equatable {
    case permissionDenied
    case missingOriginal
    case saveFailed

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Allow Drift to add photos in Settings, then try again."
        case .missingOriginal:
            return "The original image is no longer available. Open the image again and retry."
        case .saveFailed:
            return "Photos couldn't save this image. Check your available storage and try again."
        }
    }
}

struct PhotoLibraryWriter: PhotoWriting {
    func save(_ photo: DriftPhoto) async throws {
        guard FileManager.default.fileExists(atPath: photo.fileURL.path) else {
            throw PhotoLibraryError.missingOriginal
        }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotoLibraryError.permissionDenied
        }

        // Import the downloaded resource itself. A rendered UIImage/screenshot would
        // discard the hosted dimensions, animation, color profile and original bytes.
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = photo.filename
            options.uniformTypeIdentifier = photo.typeIdentifier
            options.shouldMoveFile = false
            request.addResource(with: .photo, fileURL: photo.fileURL, options: options)
        }
    }
}
