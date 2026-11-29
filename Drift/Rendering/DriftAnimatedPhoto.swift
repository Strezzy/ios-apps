import SwiftUI
import UIKit
import ImageIO

/// Original files are never modified. Playback is a memory-bounded display copy.
/// This UIKit layer is only shown after the SwiftUI shader has finished.
struct DriftAnimatedPhoto: UIViewRepresentable {
    let fileURL: URL
    let preview: UIImage
    let isPlaying: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView(image: preview)
        view.contentMode = .scaleAspectFit
        view.clipsToBounds = true
        view.isAccessibilityElement = false
        context.coordinator.view = view
        context.coordinator.load(fileURL, preview: preview, playing: isPlaying)
        return view
    }

    func updateUIView(_ view: UIImageView, context: Context) {
        if context.coordinator.url != fileURL {
            context.coordinator.load(fileURL, preview: preview, playing: isPlaying)
        } else {
            context.coordinator.playing = isPlaying
            context.coordinator.applyPlayback()
        }
    }

    static func dismantleUIView(_ view: UIImageView, coordinator: Coordinator) {
        coordinator.decodeTask?.cancel()
        view.stopAnimating()
        view.animationImages = nil
        view.image = nil
    }

    @MainActor final class Coordinator {
        weak var view: UIImageView?
        var url: URL?
        var playing = false
        var decodeTask: Task<Playback?, Never>?
        private var playback: Playback?
        private var still: UIImage?

        func load(_ url: URL, preview: UIImage, playing: Bool) {
            decodeTask?.cancel()
            self.url = url
            self.playing = playing
            still = preview
            playback = nil
            view?.stopAnimating()
            view?.animationImages = nil
            view?.image = preview
            let task = Task.detached(priority: .utility) { Self.decode(url) }
            decodeTask = task
            Task { [weak self] in
                let result = await task.value
                guard let self, self.url == url, !task.isCancelled else { return }
                self.playback = result
                self.applyPlayback()
            }
        }

        func applyPlayback() {
            guard let view else { return }
            if playing, let playback {
                if view.animationImages == nil {
                    view.animationImages = playback.frames
                    view.animationDuration = playback.duration
                    view.animationRepeatCount = 0
                }
                if !view.isAnimating { view.startAnimating() }
            } else {
                view.stopAnimating()
                view.image = still
            }
        }

        nonisolated private static func decode(_ url: URL) -> Playback? {
            guard let source = CGImageSourceCreateWithURL(url as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            let count = CGImageSourceGetCount(source)
            // Extremely long animations retain a still preview rather than exhausting memory.
            guard count > 1, count <= 180 else { return nil }
            guard let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = first[kCGImagePropertyPixelWidth] as? Int,
                  let height = first[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0 else { return nil }
            let maximumPixels = 40.0 * 1024 * 1024 / (Double(count) * 4)
            let longest = Double(max(width, height))
            let ratio = Double(width) / Double(height)
            let boundedLongest = sqrt(maximumPixels * max(ratio, 1 / ratio))
            let pixelLimit = max(64, Int(min(960, longest, boundedLongest)))
            var uniqueFrames: [UIImage] = []
            var durations: [Int] = []
            for index in 0..<count {
                if Task.isCancelled { return nil }
                guard let frame = CGImageSourceCreateThumbnailAtIndex(source, index, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: pixelLimit,
                    kCGImageSourceShouldCacheImmediately: true
                ] as CFDictionary) else { return nil }
                uniqueFrames.append(UIImage(cgImage: frame))
                let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
                let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                let png = properties?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
                let seconds = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                    ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double)
                    ?? (png?[kCGImagePropertyAPNGUnclampedDelayTime] as? Double)
                    ?? (png?[kCGImagePropertyAPNGDelayTime] as? Double)
                    ?? 0.1
                let boundedSeconds = seconds.isFinite ? min(10, max(0.02, seconds)) : 0.1
                durations.append(Int((boundedSeconds * 100).rounded()))
            }
            let total = durations.reduce(0, +)
            let divisor = durations.dropFirst().reduce(durations[0], gcd)
            // Repeated references preserve variable GIF/APNG timing without duplicate pixels.
            let tick = max(divisor, Int(ceil(Double(total) / 600)))
            var frames: [UIImage] = []
            for (frame, duration) in zip(uniqueFrames, durations) {
                frames += Array(repeating: frame, count: max(1, Int((Double(duration) / Double(tick)).rounded())))
            }
            return Playback(frames: frames, duration: Double(total) / 100)
        }

        nonisolated private static func gcd(_ a: Int, _ b: Int) -> Int {
            var x = a
            var y = b
            while y != 0 { (x, y) = (y, x % y) }
            return max(1, x)
        }
    }

    struct Playback: @unchecked Sendable {
        let frames: [UIImage]
        let duration: TimeInterval
    }
}
