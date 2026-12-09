import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum ProfilePhoto {
    /// Downsample before cropping, strip source metadata and stay within the encrypted profile budget.
    static func prepare(_ data: Data) throws -> Data {
        guard !data.isEmpty, data.count <= PixelPayload.maximumMediaBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 256,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw PixliError.invalidAvatar }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        for dimension in [ProfileAvatar.maximumDimension, 80, 64, 48, 32] {
            guard let context = CGContext(data: nil, width: dimension, height: dimension, bitsPerComponent: 8,
                                          bytesPerRow: dimension * 4, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
            context.setFillColor(CGColor(gray: 0.96, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: CGFloat(dimension), height: CGFloat(dimension)))
            context.interpolationQuality = .high
            let scale = CGFloat(dimension) / CGFloat(min(image.width, image.height))
            let width = CGFloat(image.width) * scale
            let height = CGFloat(image.height) * scale
            context.draw(image, in: CGRect(x: (CGFloat(dimension) - width) / 2,
                                           y: (CGFloat(dimension) - height) / 2, width: width, height: height))
            guard let square = context.makeImage() else { continue }
            for quality in [0.82, 0.68, 0.52, 0.36] {
                let result = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
                CGImageDestinationAddImage(destination, square, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                guard CGImageDestinationFinalize(destination), result.length <= ProfileAvatar.maximumBytes else { continue }
                let jpeg = result as Data
                try ProfileAvatar.validate(jpeg)
                return jpeg
            }
        }
        throw PixliError.invalidAvatar
    }
}
