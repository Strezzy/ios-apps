import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import Pixli

final class InboxPreviewTests: XCTestCase {
    private let metadataMarker = "PIXLI-SOURCE-PHOTO-METADATA"

    func testInboxHintIsTinyOrientationAwareAndHasNoSourceMetadata() throws {
        let original = try largePhoto()
        let hint = try XCTUnwrap(InboxPreview.pixelatedPhoto(original))
        let source = try imageSource(hint)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))

        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.png.identifier)
        XCTAssertGreaterThan(image.width, 0)
        XCTAssertGreaterThan(image.height, 0)
        XCTAssertLessThanOrEqual(max(image.width, image.height), 14)
        // The source is landscape with EXIF orientation 6, so the rendered hint is portrait.
        XCTAssertLessThan(image.width, image.height)
        XCTAssertEqual(Double(image.width) / Double(image.height), 0.5, accuracy: 0.1)
        XCTAssertLessThan(hint.count, original.count)
        try assertSourceMetadataAbsent(hint)
    }

    func testProfilePhotoNormalizesLargeOrientedImageWithinEncryptedBudget() throws {
        let original = try largePhoto()
        let originalProperties = try properties(original)
        XCTAssertNotNil(originalProperties[kCGImagePropertyGPSDictionary as String], "The fixture must contain metadata to exercise stripping.")
        let originalTIFF = try XCTUnwrap(originalProperties[kCGImagePropertyTIFFDictionary as String] as? [String: Any])
        XCTAssertEqual(originalTIFF[kCGImagePropertyTIFFArtist as String] as? String, metadataMarker)

        let avatar = try ProfilePhoto.prepare(original)
        let source = try imageSource(avatar)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))

        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
        XCTAssertLessThanOrEqual(avatar.count, ProfileAvatar.maximumBytes)
        XCTAssertGreaterThan(image.width, 0)
        XCTAssertEqual(image.width, image.height)
        XCTAssertLessThanOrEqual(image.width, ProfileAvatar.maximumDimension)
        XCTAssertNoThrow(try ProfileAvatar.validate(avatar))
        try assertSourceMetadataAbsent(avatar)
        // A centered square crop excludes the red and blue ends of this landscape source.
        for y in [image.height / 8, image.height / 2, image.height * 7 / 8] {
            let pixel = try rgbaPixel(image, x: image.width / 2, y: y)
            XCTAssertGreaterThan(Int(pixel[1]), Int(pixel[0]) + 50)
            XCTAssertGreaterThan(Int(pixel[1]), Int(pixel[2]) + 50)
        }
    }

    func testMalformedImagesAreRejectedAndTextHintsAreSingleLineAndBounded() throws {
        for invalid in [Data(), Data("not a photo".utf8)] {
            XCTAssertNil(InboxPreview.pixelatedPhoto(invalid))
            XCTAssertThrowsError(try ProfilePhoto.prepare(invalid))
        }
        XCTAssertNil(InboxPreview.text(nil))
        XCTAssertNil(InboxPreview.text(" \n\t\u{00A0}"))
        XCTAssertEqual(InboxPreview.text("  Hello,\n\tworld!\u{00A0} "), "Hello, world!")
        let hint = try XCTUnwrap(InboxPreview.text(String(repeating: "👩🏽‍💻", count: 100)))
        XCTAssertEqual(hint.count, 80)
        XCTAssertFalse(hint.contains("\n"))
    }

    /// The center is green; both cropped-away ends have clearly different colors.
    private func largePhoto() throws -> Data {
        let width = 1600, height = 800
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.9, green: 0.04, blue: 0.03, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        context.setFillColor(CGColor(red: 0.03, green: 0.8, blue: 0.05, alpha: 1))
        context.fill(CGRect(x: 400, y: 0, width: 800, height: CGFloat(height)))
        context.setFillColor(CGColor(red: 0.03, green: 0.04, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 1200, y: 0, width: 400, height: CGFloat(height)))
        let image = try XCTUnwrap(context.makeImage())
        let result = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil))
        let metadata: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.92,
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 51.5,
                                          kCGImagePropertyGPSLatitudeRef: "N",
                                          kCGImagePropertyGPSLongitude: 0.12,
                                          kCGImagePropertyGPSLongitudeRef: "W"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: metadataMarker]
        ]
        CGImageDestinationAddImage(destination, image, metadata as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return result as Data
    }

    private func imageSource(_ data: Data) throws -> CGImageSource {
        try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
    }

    private func properties(_ data: Data) throws -> [String: Any] {
        let source = try imageSource(data)
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    }

    private func assertSourceMetadataAbsent(_ data: Data, file: StaticString = #filePath, line: UInt = #line) throws {
        let metadata = try properties(data)
        XCTAssertNil(metadata[kCGImagePropertyGPSDictionary as String], file: file, line: line)
        let tiff = metadata[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        XCTAssertNil(tiff?[kCGImagePropertyTIFFArtist as String], file: file, line: line)
        XCTAssertNotEqual(metadata[kCGImagePropertyOrientation as String] as? Int, 6, file: file, line: line)
        XCTAssertNil(data.range(of: Data(metadataMarker.utf8)), file: file, line: line)
    }

    private func rgbaPixel(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        let sample = try XCTUnwrap(image.cropping(to: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1)))
        var bytes = [UInt8](repeating: 0, count: 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                 bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return bytes
    }
}
