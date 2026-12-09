import SwiftUI
import AVKit
import UniformTypeIdentifiers
import ImageIO

enum PixelImage {
    static func preview(_ data: Data, maximumDimension: Int = 2048) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumDimension,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// AVFoundation reads bounded ranges directly from memory. Disappearing videos
/// never need a decrypted playback file on disk.
final class MemoryVideoAsset: NSObject, AVAssetResourceLoaderDelegate {
    let asset: AVURLAsset
    private let bytes: Data
    private let type: String
    private let queue = DispatchQueue(label: "com.billy.pixli.video.memory")
    init(data: Data, filename: String) {
        bytes = data
        let ext = (filename as NSString).pathExtension
        type = UTType(filenameExtension: ext)?.identifier ?? UTType.quickTimeMovie.identifier
        asset = AVURLAsset(url: URL(string: "pixli-memory://\(UUID().uuidString)/media.mov")!)
        super.init()
        asset.resourceLoader.setDelegate(self, queue: queue)
    }
    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if let info = request.contentInformationRequest {
            info.contentType = type; info.contentLength = Int64(bytes.count); info.isByteRangeAccessSupported = true
        }
        if let data = request.dataRequest {
            let offset = max(data.currentOffset, data.requestedOffset)
            guard offset >= 0, offset <= Int64(bytes.count) else { request.finishLoading(with: CocoaError(.fileReadCorruptFile)); return true }
            let start = Int(offset)
            let remainingRequest = max(0, Int64(data.requestedLength) - (offset - data.requestedOffset))
            let count = data.requestsAllDataToEndOfResource ? bytes.count - start : min(bytes.count - start, Int(remainingRequest))
            if count > 0 { data.respond(with: bytes.subdata(in: start..<(start + count))) }
        }
        request.finishLoading(); return true
    }
}

struct MediaSurface: View {
    let data: Data
    let kind: PixelKind
    let filename: String
    var playing = true
    var protectedPhoto = false
    var looping = true
    var onReady: () -> Void = { }
    var onPlaybackDuration: (TimeInterval) -> Void = { _ in }
    var onPlaybackEnded: () -> Void = { }
    var onFailure: (String) -> Void = { _ in }
    var filling = false
    @State private var player: AVPlayer?
    @State private var memoryVideo: MemoryVideoAsset?
    @State private var playbackError: String?
    @State private var looper: AVPlayerLooper?
    @State private var image: UIImage?
    @State private var endObserver: NSObjectProtocol?
    @State private var itemObservation: NSKeyValueObservation?
    @State private var loading = true

    var body: some View {
        Group {
            if kind == .photo, let image {
                if protectedPhoto {
                    ProtectedPhotoSurface(image: image).onAppear(perform: onReady)
                } else {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: filling ? .fill : .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).clipped().onAppear(perform: onReady)
                }
            } else if kind == .video {
                if let player {
                    PlayerSurface(player: player, filling: filling, onReady: onReady)
                } else if let playbackError {
                    ContentUnavailableView("Video couldn't open", systemImage: "play.slash", description: Text(playbackError))
                } else { ProgressView().tint(.white) }
            } else if kind == .text {
                Text(String(data: data, encoding: .utf8) ?? "")
                    .font(.system(size: 28, weight: .medium, design: .rounded))
                    .foregroundStyle(.white).padding(30).onAppear(perform: onReady)
            } else if loading {
                ProgressView().tint(.white)
            } else {
                ContentUnavailableView("Couldn't display this Pixel", systemImage: "photo.badge.exclamationmark")
            }
        }
        .task {
            if kind == .photo {
                image = PixelImage.preview(data); loading = false
                if image == nil { onFailure("This photo could not be decoded.") }
                return
            }
            guard kind == .video, player == nil else { return }
            let memory = MemoryVideoAsset(data: data, filename: filename)
            memoryVideo = memory
            do {
                guard try await memory.asset.load(.isPlayable) else { throw CocoaError(.fileReadCorruptFile) }
                guard !Task.isCancelled else { return }
                if let duration = try? await memory.asset.load(.duration) {
                    let seconds = CMTimeGetSeconds(duration)
                    if seconds.isFinite && seconds > 0 { onPlaybackDuration(seconds) }
                }
                guard !Task.isCancelled else { return }
                let item = AVPlayerItem(asset: memory.asset)
                let playback: AVPlayer
                if looping {
                    let queue = AVQueuePlayer()
                    looper = AVPlayerLooper(player: queue, templateItem: item)
                    playback = queue
                } else {
                    playback = AVPlayer(playerItem: item)
                    endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                        object: item, queue: .main) { _ in onPlaybackEnded() }
                }
                itemObservation = item.observe(\.status, options: [.initial, .new]) { item, _ in
                    if item.status == .failed {
                        let message = item.error?.localizedDescription ?? "This video could not be played."
                        DispatchQueue.main.async { onFailure(message) }
                    }
                }
                player = playback; loading = false
                if playing { playback.play() }
            } catch {
                guard !Task.isCancelled else { return }
                playbackError = error.localizedDescription; loading = false
                onFailure(error.localizedDescription)
            }
        }
        .onChange(of: playing) { _, value in if value { player?.play() } else { player?.pause() } }
        .onDisappear {
            if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
            endObserver = nil; itemObservation?.invalidate(); itemObservation = nil
            player?.pause(); looper?.disableLooping(); looper = nil; player = nil
            memoryVideo?.asset.cancelLoading()
            memoryVideo = nil; image = nil
        }
    }
}

private struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    let filling: Bool
    let onReady: () -> Void
    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView(); view.playerLayer.videoGravity = filling ? .resizeAspectFill : .resizeAspect
        view.readiness = view.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { layer, _ in
            if layer.isReadyForDisplay { DispatchQueue.main.async { onReady() } }
        }
        return view
    }
    func updateUIView(_ view: PlayerLayerView, context: Context) { view.playerLayer.player = player }
    static func dismantleUIView(_ view: PlayerLayerView, coordinator: ()) { view.readiness?.invalidate(); view.playerLayer.player = nil }
    final class PlayerLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var readiness: NSKeyValueObservation?
    }
}

/// A public-API experiment, not a guarantee. Capture compositing needs physical-device testing.
struct ProtectedPhotoSurface: View {
    let image: UIImage
    @State private var hint: UIImage?
    var body: some View {
        ZStack {
            Color(red: 0.015, green: 0.04, blue: 0.075)
            if let hint {
                Image(uiImage: hint).resizable().scaledToFit().blur(radius: 24)
            }
            Text("Nice try.").font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(.white)
            ProtectedSampleBufferView(image: image)
        }
        .onAppear {
            // Only a tiny color hint is present in the fallback layer; blurring
            // a full-resolution hidden image would retain unnecessary detail.
            let size = CGSize(width: 10, height: max(1, 10 * image.size.height / max(1, image.size.width)))
            let format = UIGraphicsImageRendererFormat(); format.scale = 1
            hint = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        }
    }
}

private struct ProtectedSampleBufferView: UIViewRepresentable {
    let image: UIImage
    func makeUIView(context: Context) -> SampleView { SampleView() }
    func updateUIView(_ view: SampleView, context: Context) { view.show(image) }
    static func dismantleUIView(_ view: SampleView, coordinator: ()) { view.displayLayer.flushAndRemoveImage() }
    final class SampleView: UIView {
        let displayLayer = AVSampleBufferDisplayLayer()
        private var lastImage: UIImage?
        override init(frame: CGRect) {
            super.init(frame: frame)
            displayLayer.preventsCapture = true
            displayLayer.videoGravity = .resizeAspect
            layer.addSublayer(displayLayer)
        }
        required init?(coder: NSCoder) { nil }
        override func layoutSubviews() { super.layoutSubviews(); displayLayer.frame = bounds }
        func show(_ image: UIImage) {
            guard lastImage !== image else { return }; lastImage = image
            let maxDimension: CGFloat = 1600
            let scale = min(1, maxDimension / max(image.size.width, image.size.height))
            let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
            let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
            guard let cg = UIGraphicsImageRenderer(size: size, format: format).image(actions: { _ in image.draw(in: CGRect(origin: .zero, size: size)) }).cgImage else { return }
            var buffer: CVPixelBuffer?
            let attrs = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
            guard CVPixelBufferCreate(kCFAllocatorDefault, cg.width, cg.height, kCVPixelFormatType_32BGRA, attrs, &buffer) == kCVReturnSuccess,
                  let buffer else { return }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: cg.width, height: cg.height,
                                       bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                       space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                context.translateBy(x: 0, y: CGFloat(cg.height)); context.scaleBy(x: 1, y: -1)
                context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            var description: CMVideoFormatDescription?
            guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &description) == noErr,
                  let description else { return }
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                  formatDescription: description, sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
                  let sample else { return }
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) {
                let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
                CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                     Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            }
            displayLayer.flushAndRemoveImage()
            displayLayer.enqueue(sample)
        }
    }
}
