import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A decoded, bounded image fits the existing v1 encrypted metadata budget.
enum ProfileAvatar {
    static let maximumBytes = 2 * 1024
    static let maximumDimension = 96

    static func validate(_ data: Data) throws {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard !data.isEmpty, data.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, options),
              CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source), type as String == UTType.jpeg.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= maximumDimension, height <= maximumDimension,
              let image = CGImageSourceCreateImageAtIndex(source, 0, options),
              image.width == width, image.height == height else { throw PixliError.invalidAvatar }
    }
}
