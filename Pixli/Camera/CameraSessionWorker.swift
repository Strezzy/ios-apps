import AVFoundation
import ImageIO
import UIKit

/// Session state and delegate completion handling are serialized on `queue`.
/// No captured media is written to Photos or included in device backups.
final class CameraSessionWorker: NSObject, AVCapturePhotoCaptureDelegate, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    enum Event {
        case phase(CameraPhase)
        case cameraDevice(AVCaptureDevice)
        case recordingStarted(UUID)
        case recordingFinished(UUID, CapturedMedia?, String?)
        case photoFinished(UUID, CapturedMedia?, String?)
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
    private var photoRequests: [Int64: (generation: UInt64, filename: String, requestID: UUID)] = [:]
    private var recordingGeneration: UInt64?
    private var recordingRequestID: UUID?
    private var wantsRecording = false
    private var recordingURL: URL?
    private var observers: [NSObjectProtocol] = []
    private var captureRotationAngle: CGFloat?
    private static let maximumBytes = CameraCaptureLimits.maximumBytes

    override init() {
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in
            self?.queue.async { [weak self] in
                guard let self else { return }
                generation &+= 1
                wantsRecording = false
                if movieOutput.isRecording { movieOutput.stopRecording() }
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
                if let device = videoInput?.device { onEvent?(.cameraDevice(device)) }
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

    func cancelCapture() {
        queue.async { [self] in
            generation &+= 1
            wantsRecording = false
            if movieOutput.isRecording { movieOutput.stopRecording() }
        }
    }

    func setCaptureRotation(_ angle: CGFloat, deviceID: String) {
        queue.async { [self] in
            guard angle.isFinite, videoInput?.device.uniqueID == deviceID else { return }
            captureRotationAngle = angle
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
        movieOutput.maxRecordedDuration = CMTime(seconds: CameraCaptureLimits.maximumRecordingSeconds, preferredTimescale: 600)
        movieOutput.maxRecordedFileSize = Int64(Self.maximumBytes - 1024 * 1024)
        movieOutput.minFreeDiskSpaceLimit = 50 * 1024 * 1024
        configured = true
        front = device.position == .front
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
                onEvent?(.phase(.configuring))
                session.beginConfiguration()
                session.removeInput(previous)
                if session.canAddInput(input) {
                    session.addInput(input)
                    videoInput = input
                    front = position == .front
                    captureRotationAngle = nil
                    configurePhotoDimensions()
                } else {
                    session.addInput(previous)
                }
                session.commitConfiguration()
                if let active = videoInput?.device { onEvent?(.cameraDevice(active)) }
                onEvent?(.phase(.ready))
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

    func capturePhoto(requestID: UUID) {
        queue.async { [self] in
            guard desiredRunning, session.isRunning, photoRequests.isEmpty,
                  recordingGeneration == nil else {
                onEvent?(.photoFinished(requestID, nil, "Wait for the camera to be ready.")); return
            }
            let usesHEIF = photoOutput.availablePhotoCodecTypes.contains(.hevc)
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: usesHEIF ? AVVideoCodecType.hevc : .jpeg])
            settings.photoQualityPrioritization = .quality
            settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
            if let device = videoInput?.device, device.hasFlash {
                settings.flashMode = flash ? .on : .off
            }
            do { try configureConnection(photoOutput.connection(with: .video)) }
            catch { onEvent?(.photoFinished(requestID, nil, error.localizedDescription)); return }
            photoRequests[settings.uniqueID] = (generation, "Pixel-\(UUID().uuidString).\(usesHEIF ? "heic" : "jpg")", requestID)
            photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let identifier = photo.resolvedSettings.uniqueID
        let bytes = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { [self] in
            guard let request = photoRequests.removeValue(forKey: identifier), request.generation == generation, desiredRunning else { return }
            guard let bytes else { onEvent?(.photoFinished(request.requestID, nil, "The photo could not be captured. Please try again.")); return }
            guard bytes.count <= Self.maximumBytes else {
                onEvent?(.photoFinished(request.requestID, nil, "This photo is larger than the 20 MB limit for this version.")); return
            }
            let media = CapturedMedia(data: bytes, kind: .photo, filename: request.filename, thumbnail: Self.thumbnail(from: bytes))
            onEvent?(.photoFinished(request.requestID, media, nil))
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        guard error != nil else { return }
        queue.async { [self] in
            guard let request = photoRequests.removeValue(forKey: resolvedSettings.uniqueID), request.generation == generation, desiredRunning else { return }
            onEvent?(.photoFinished(request.requestID, nil, "The photo could not be captured. Please try again."))
        }
    }

    func startRecording(requestID: UUID) {
        queue.async { [self] in
            guard desiredRunning, session.isRunning, photoRequests.isEmpty, recordingGeneration == nil else {
                onEvent?(.recordingFinished(requestID, nil, "Wait for the camera to finish the previous capture."))
                return
            }
            do {
                try addMicrophone()
                let directory = try temporaryDirectory()
                let url = directory.appendingPathComponent("\(UUID().uuidString).mov")
                recordingGeneration = generation
                recordingRequestID = requestID
                wantsRecording = true
                recordingURL = url
                let connection = movieOutput.connection(with: .video)
                try configureConnection(connection)
                if let connection, movieOutput.availableVideoCodecTypes.contains(.hevc) {
                    movieOutput.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.hevc], for: connection)
                }
                movieOutput.startRecording(to: url, recordingDelegate: self)
            } catch {
                recordingGeneration = nil
                recordingRequestID = nil
                wantsRecording = false
                if let url = recordingURL { try? FileManager.default.removeItem(at: url) }
                recordingURL = nil
                removeMicrophone()
                onEvent?(.recordingFinished(requestID, nil, "The video could not start. \(error.localizedDescription)"))
            }
        }
    }

    func stopRecording(requestID: UUID) {
        queue.async { [self] in
            guard recordingRequestID == requestID else { return }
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
            guard recordingURL == fileURL else { return }
            guard recordingGeneration == generation, desiredRunning,
                  wantsRecording, let requestID = recordingRequestID else {
                movieOutput.stopRecording()
                return
            }
            onEvent?(.recordingStarted(requestID))
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        queue.async { [self] in
            // A stale file callback must not finish or deactivate a newer clip.
            guard recordingURL == outputFileURL, let requestID = recordingRequestID else {
                try? FileManager.default.removeItem(at: outputFileURL)
                return
            }
            let expectedGeneration = recordingGeneration
            recordingGeneration = nil
            recordingRequestID = nil
            wantsRecording = false
            recordingURL = nil
            removeMicrophone()
            defer { try? FileManager.default.removeItem(at: outputFileURL) }
            guard expectedGeneration == generation, desiredRunning else {
                onEvent?(.recordingFinished(requestID, nil, nil))
                return
            }
            let recordingFinished = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? false
            guard error == nil || recordingFinished else {
                onEvent?(.recordingFinished(requestID, nil, "The recording was interrupted. Please try again.")); return
            }
            do {
                let values = try outputFileURL.resourceValues(forKeys: [.fileSizeKey])
                guard let size = values.fileSize, size > 0, size <= Self.maximumBytes else { throw CaptureFailure.tooLarge }
                let data = try Data(contentsOf: outputFileURL)
                guard data.count <= Self.maximumBytes else { throw CaptureFailure.tooLarge }
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: outputFileURL))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 1200, height: 1200)
                let image = (try? generator.copyCGImage(at: .zero, actualTime: nil)).map { UIImage(cgImage: $0) }
                let media = CapturedMedia(data: data, kind: .video, filename: "Pixel-\(UUID().uuidString).mov", thumbnail: image)
                onEvent?(.recordingFinished(requestID, media, nil))
            } catch { onEvent?(.recordingFinished(requestID, nil, error.localizedDescription)) }
        }
    }

    private func configureConnection(_ connection: AVCaptureConnection?) throws {
        guard let connection, let angle = captureRotationAngle,
              connection.isVideoRotationAngleSupported(angle) else { throw CaptureFailure.rotationUnavailable }
        // Freeze the capture angle when the shutter is pressed or a movie
        // begins. Preview rotation remains live during the recording.
        connection.videoRotationAngle = angle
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
        case unavailable, microphone, tooLarge, rotationUnavailable
        var errorDescription: String? {
            switch self {
            case .unavailable: return "A camera is not available on this device. You can still choose a photo from your library."
            case .microphone: return "The microphone is unavailable."
            case .tooLarge: return "This video exceeds the 20 MB limit. Try a shorter recording."
            case .rotationUnavailable: return "The camera is still adjusting. Please try again."
            }
        }
    }
}
