import XCTest
import AVFoundation
import UIKit
import CryptoKit
@testable import Pixli

final class MediaPipelineTests: XCTestCase {
    private enum FixtureError: Error { case cannotWrite, timedOut, cannotCreateBuffer, appendFailed, invalidOutput }

    func testMemoryVideoLoadsAndDecodesWithoutOriginalFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Pixli-video-fixture-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeVideo(to: url)
        let bytes = try Data(contentsOf: url)
        let hash = Data(SHA256.hash(data: bytes))
        try FileManager.default.removeItem(at: url)
        let memory = MemoryVideoAsset(data: bytes, filename: "original.mp4")
        XCTAssertFalse(memory.asset.url.isFileURL)
        let playable = try await memory.asset.load(.isPlayable)
        let duration = try await memory.asset.load(.duration)
        let tracks = try await memory.asset.loadTracks(withMediaType: .video)
        XCTAssertTrue(playable)
        XCTAssertEqual(tracks.count, 1)
        XCTAssertGreaterThan(duration.seconds, 0.3)
        XCTAssertLessThan(duration.seconds, 1.0)
        let generator = AVAssetImageGenerator(asset: memory.asset)
        let frame = try await generator.image(at: CMTime(seconds: 0.2, preferredTimescale: 600))
        XCTAssertEqual(frame.image.width, 64)
        XCTAssertEqual(frame.image.height, 64)
        XCTAssertEqual(Data(SHA256.hash(data: bytes)), hash)
        withExtendedLifetime(memory) { }
    }

    func testPreviewDownsamplesWithoutChangingOriginalBytes() async throws {
        let original: Data = try await MainActor.run {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2400, height: 1600), format: format)
            let image = renderer.image { context in
                UIColor.systemCyan.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 2400, height: 1600))
                UIColor.systemBlue.setFill()
                context.fill(CGRect(x: 1200, y: 0, width: 1200, height: 1600))
            }
            return try XCTUnwrap(image.jpegData(compressionQuality: 0.94))
        }
        let before = Data(SHA256.hash(data: original))
        let preview = try XCTUnwrap(PixelImage.preview(original, maximumDimension: 320)?.cgImage)
        XCTAssertLessThanOrEqual(max(preview.width, preview.height), 320)
        XCTAssertEqual(Double(preview.width) / Double(preview.height), 1.5, accuracy: 0.02)
        XCTAssertEqual(Data(SHA256.hash(data: original)), before)
        XCTAssertNil(PixelImage.preview(Data("not an image".utf8)))
    }

    private func writeVideo(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 128_000, AVVideoMaxKeyFrameIntervalKey: 1]
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64,
            kCVPixelBufferHeightKey as String: 64,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        guard writer.canAdd(input) else { throw FixtureError.cannotWrite }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? FixtureError.cannotWrite }
        writer.startSession(atSourceTime: .zero)
        for index in 0..<6 {
            var attempts = 0
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, attempts < 500 else { throw writer.error ?? FixtureError.timedOut }
                attempts += 1
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            var output: CVPixelBuffer?
            let attributes = [kCVPixelBufferCGImageCompatibilityKey: true,
                              kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
            guard CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, attributes, &output) == kCVReturnSuccess,
                  let buffer = output else { throw FixtureError.cannotCreateBuffer }
            CVPixelBufferLockBaseAddress(buffer, [])
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw FixtureError.cannotCreateBuffer }
            let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
            let pixels = base.assumingMemoryBound(to: UInt8.self)
            for y in 0..<64 {
                for x in 0..<64 {
                    let offset = y * rowBytes + x * 4
                    pixels[offset] = UInt8(20 + index * 20)
                    pixels[offset + 1] = UInt8(x * 3)
                    pixels[offset + 2] = UInt8(y * 3)
                    pixels[offset + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 10)) else {
                throw writer.error ?? FixtureError.appendFailed
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 6, timescale: 10))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? FixtureError.invalidOutput }
    }
}
