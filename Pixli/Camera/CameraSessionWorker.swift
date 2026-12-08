import AVFoundation
import ImageIO
import UIKit

/// Session state and delegate completion handling are serialized on `queue`.
/// No captured media is written to Photos or included in device backups.
final class CameraSessionWorker: NSObject, AVCapturePhotoCaptureDelegate, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    enum Event {
        case phase(CameraPhase)
        case cameraPosition(Bool)
        case recordingStarted
        case recordingStopped
        case captured(CapturedMedia)
        case failure(String)
    }

    let session = AVCaptureSession()
    var onEvent: ((Event) -> Void)?
    private let queue = DispatchQueue(label: "app.pixli.camera", qos: .userInitiated)
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var desiredRunning = false
    private var configured = false
    private var front = false
    private var flash = false
    private var generation: UInt64 = 0
    private var photoRequests: [Int64: (generation: UInt64, filename: String)] = [:]
    private var recordingGeneration: UInt64?
    private var wantsRecording = false
    private var recordingURL: URL?
    private var observers: [NSObjectProtocol] = []
    private static let maximumBytes = 20 * 1024 * 1024

    override init() {
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in
            self?.queue.async { [weak self] in
                guard let self else { return }
                generation &+= 1
                wantsRecording = false
                if movieOutput.isRecording { movieOutput.stopRecording() }
                onEvent?(.recordingStopped)
                onEvent?(.phase(.interrupted))
            }
        })
        observers.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { [weak self] _ in
            self?.queue.async { [weak self] in
                guard let self, desiredRunning else { return }
                if !session.isRunning { session.startRunning() }
                onEvent?(.phase(session.isRunning ? .ready : .unavailable))
            }
        })
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] notification in
            let code = (notification.userInfo?[AVCaptureSessionErrorKey] as? AVError)?.code
            self?.queue.async { [weak self] in
                guard let self, desiredRunning else { return }
                generation &+= 1
                wantsRecording = false
                if movieOutput.isRecording { movieOutput.stopRecording() }
                if code == .mediaServicesWereReset {
                    if !session.isRunning { session.startRunning() }
                    onEvent?(.phase(session.isRunning ? .ready : .unavailable))
                } else {
                    onEvent?(.phase(.unavailable))
                }
                onEvent?(.failure("The camera was interrupted. Please try again."))
            }
        })
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func start() {
        queue.async { [self] in
            desiredRunning = true
            do {
                if !configured { try configure() }
                if !session.isRunning { session.startRunning() }
                guard session.isRunning else { throw CaptureFailure.unavailable }
                onEvent?(.phase(.ready))
            } catch {
                onEvent?(.phase(.unavailable))
                onEvent?(.failure(error.localizedDescription))
            }
        }
    }

    func stop() {
        queue.async { [self] in
            desiredRunning = false
            generation &+= 1
            wantsRecording = false
            if movieOutput.isRecording { movieOutput.stopRecording() }
            if session.isRunning { session.stopRunning() }
            if recordingGeneration == nil { removeMicrophone() }
        }
    }

    private func configure() throws {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video) else { throw CaptureFailure.unavailable }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer {
            if !configured {
                session.inputs.forEach(session.removeInput)
                session.outputs.forEach(session.removeOutput)
                videoInput = nil
            }
            session.commitConfiguration()
        }
        session.automaticallyConfiguresApplicationAudioSession = false
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        guard session.canAddInput(input) else { throw CaptureFailure.unavailable }
        session.addInput(input)
        videoInput = input
        guard session.canAddOutput(photoOutput) else { throw CaptureFailure.unavailable }
        session.addOutput(photoOutput)
        guard session.canAddOutput(movieOutput) else { throw CaptureFailure.unavailable }
        session.addOutput(movieOutput)
        photoOutput.maxPhotoQualityPrioritization = .quality
        configurePhotoDimensions()
        movieOutput.maxRecordedDuration = CMTime(seconds: 15, preferredTimescale: 600)
        movieOutput.maxRecordedFileSize = Int64(Self.maximumBytes - 1024 * 1024)
        movieOutput.minFreeDiskSpaceLimit = 50 * 1024 * 1024
        configured = true
        front = device.position == .front
        onEvent?(.cameraPosition(front))
        removeAbandonedTemporaryFiles()
    }

    private func configurePhotoDimensions() {
        guard let device = videoInput?.device,
              let dimensions = device.activeFormat.supportedMaxPhotoDimensions.max(by: {
                  Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
              }) else { return }
        photoOutput.maxPhotoDimensions = dimensions
    }

    func flip() {
        queue.async { [self] in
            guard desiredRunning, configured, !movieOutput.isRecording,
                  recordingGeneration == nil, photoRequests.isEmpty,
                  let previous = videoInput else { return }
            let position: AVCaptureDevice.Position = front ? .back : .front
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) else {
                onEvent?(.failure("That camera is not available.")); return
            }
            do {
                let input = try AVCaptureDeviceInput(device: device)
                session.beginConfiguration()
                session.removeInput(previous)
                if session.canAddInput(input) {
                    session.addInput(input)
                    videoInput = input
                    front = position == .front
                    configurePhotoDimensions()
                } else {
                    session.addInput(previous)
                }
                session.commitConfiguration()
                onEvent?(.cameraPosition(front))
            } catch { onEvent?(.failure("The camera could not be switched.")) }
        }
    }

    func setFlash(_ enabled: Bool) { queue.async { [self] in flash = enabled } }

    func focus(at point: CGPoint) {
        queue.async { [self] in
            guard let device = videoInput?.device, desiredRunning else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                    device.focusPointOfInterest = point
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposurePointOfInterest = point
                    device.exposureMode = .continuousAutoExposure
                }
            } catch { /* Focus is a best-effort control; capture remains available. */ }
        }
    }

    func capturePhoto() {
        queue.async { [self] in
            guard desiredRunning, session.isRunning, photoRequests.isEmpty,
                  recordingGeneration == nil else {
                onEvent?(.failure("Wait for the camera to be ready.")); return
            }
            let usesHEIF = photoOutput.availablePhotoCodecTypes.contains(.hevc)
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: usesHEIF ? AVVideoCodecType.hevc : .jpeg])
            settings.photoQualityPrioritization = .quality
            settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
            if let device = videoInput?.device, device.hasFlash {
                settings.flashMode = flash ? .on : .off
            }
            configureConnection(photoOutput.connection(with: .video))
            photoRequests[settings.uniqueID] = (generation, "Pixel-\(UUID().uuidString).\(usesHEIF ? "heic" : "jpg")")
            photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let identifier = photo.resolvedSettings.uniqueID
        let bytes = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { [self] in
            guard let request = photoRequests.removeValue(forKey: identifier), request.generation == generation, desiredRunning else { return }
            guard let bytes else { onEvent?(.failure("The photo could not be captured. Please try again.")); return }
            guard bytes.count <= Self.maximumBytes else {
                onEvent?(.failure("This photo is larger than the 20 MB limit for this version.")); return
            }
            onEvent?(.captured(CapturedMedia(data: bytes, kind: .photo, filename: request.filename, thumbnail: Self.thumbnail(from: bytes))))
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        guard error != nil else { return }
        queue.async { [self] in
            guard let request = photoRequests.removeValue(forKey: resolvedSettings.uniqueID), request.generation == generation, desiredRunning else { return }
            onEvent?(.failure("The photo could not be captured. Please try again."))
        }
    }

    func startRecording() {
        queue.async { [self] in
            guard desiredRunning, session.isRunning, photoRequests.isEmpty, recordingGeneration == nil else { return }
            do {
                try addMicrophone()
                let directory = try temporaryDirectory()
                let url = directory.appendingPathComponent("\(UUID().uuidString).mov")
                recordingGeneration = generation
                wantsRecording = true
                recordingURL = url
                let connection = movieOutput.connection(with: .video)
                configureConnection(connection)
                if let connection, movieOutput.availableVideoCodecTypes.contains(.hevc) {
                    movieOutput.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.hevc], for: connection)
                }
                movieOutput.startRecording(to: url, recordingDelegate: self)
            } catch {
                recordingGeneration = nil
                wantsRecording = false
                removeMicrophone()
                onEvent?(.failure("The video could not start. \(error.localizedDescription)"))
            }
        }
    }

    func stopRecording() {
        queue.async { [self] in
            wantsRecording = false
            if movieOutput.isRecording { movieOutput.stopRecording() }
        }
    }

    private func addMicrophone() throws {
        guard audioInput == nil else { return }
        guard let device = AVCaptureDevice.default(for: .audio) else { throw CaptureFailure.microphone }
        let input = try AVCaptureDeviceInput(device: device)
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker])
        try audioSession.setActive(true)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { throw CaptureFailure.microphone }
        session.addInput(input)
        audioInput = input
    }

    private func removeMicrophone() {
        if let input = audioInput {
            session.beginConfiguration()
            session.removeInput(input)
            session.commitConfiguration()
            audioInput = nil
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        queue.async { [self] in
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: fileURL.path)
            guard recordingGeneration == generation, desiredRunning, wantsRecording else { movieOutput.stopRecording(); return }
            onEvent?(.recordingStarted)
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        queue.async { [self] in
            let expectedGeneration = recordingGeneration
            recordingGeneration = nil
            wantsRecording = false
            recordingURL = nil
            removeMicrophone()
            onEvent?(.recordingStopped)
            defer { try? FileManager.default.removeItem(at: outputFileURL) }
            guard expectedGeneration == generation, desiredRunning else { return }
            let recordingFinished = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? false
            guard error == nil || recordingFinished else {
                onEvent?(.failure("The recording was interrupted. Please try again.")); return
            }
            do {
                let values = try outputFileURL.resourceValues(forKeys: [.fileSizeKey])
                guard let size = values.fileSize, size > 0, size <= Self.maximumBytes else { throw CaptureFailure.tooLarge }
                let data = try Data(contentsOf: outputFileURL)
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: outputFileURL))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 1200, height: 1200)
                let image = (try? generator.copyCGImage(at: .zero, actualTime: nil)).map { UIImage(cgImage: $0) }
                onEvent?(.captured(CapturedMedia(data: data, kind: .video, filename: "Pixel-\(UUID().uuidString).mov", thumbnail: image)))
            } catch { onEvent?(.failure(error.localizedDescription)) }
        }
    }

    private func configureConnection(_ connection: AVCaptureConnection?) {
        guard let connection else { return }
        if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = front
        }
        if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .auto }
    }

    private func temporaryDirectory() throws -> URL {
        var directory = FileManager.default.temporaryDirectory.appendingPathComponent("PixliCamera", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory
    }

    private func removeAbandonedTemporaryFiles() {
        guard let directory = try? temporaryDirectory(),
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "mov" { try? FileManager.default.removeItem(at: file) }
    }

    static func thumbnail(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1200,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    private enum CaptureFailure: LocalizedError {
        case unavailable, microphone, tooLarge
        var errorDescription: String? {
            switch self {
            case .unavailable: return "A camera is not available on this device. You can still choose a photo from your library."
            case .microphone: return "The microphone is unavailable."
            case .tooLarge: return "This video exceeds the 20 MB limit. Try a shorter recording."
            }
        }
    }
}
