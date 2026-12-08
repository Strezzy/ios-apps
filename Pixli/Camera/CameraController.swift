import AVFoundation
import Combine
import SwiftUI
import UIKit

struct CapturedMedia: Identifiable {
    let id: UUID
    let data: Data
    let kind: PixelKind
    let filename: String
    let thumbnail: UIImage?

    init(id: UUID = UUID(), data: Data, kind: PixelKind, filename: String, thumbnail: UIImage?) {
        self.id = id
        self.data = data
        self.kind = kind
        self.filename = filename
        self.thumbnail = thumbnail
    }
}

enum CameraPhase: Equatable {
    case idle, requestingPermission, configuring, ready, interrupted, unavailable
}

/// The UI-facing camera state. All capture-session work belongs to the worker's
/// serial queue; calling these methods never starts a session on the main thread.
@MainActor
final class CameraController: ObservableObject {
    @Published private(set) var authorization = AVCaptureDevice.authorizationStatus(for: .video)
    @Published private(set) var phase: CameraPhase = .idle
    @Published var error: String?
    @Published private(set) var isRecording = false
    @Published private(set) var isCapturing = false
    @Published private(set) var flashEnabled = false
    @Published private(set) var usingFrontCamera = false
    @Published private(set) var recordingSeconds: Double = 0
    @Published var captured: CapturedMedia?

    var session: AVCaptureSession { worker.session }
    var isReady: Bool { phase == .ready }

    private let worker = CameraSessionWorker()
    private var desiredRunning = false
    private var generation = UUID()
    private var permissionRequestRunning = false
    private var recordingRequested = false
    private var recordingTimer: Timer?
    private var recordingStartedAt: Date?

    init() {
        worker.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in self?.receive(event) }
        }
    }

    deinit {
        recordingTimer?.invalidate()
        worker.stop()
    }

    /// Call when the person enters the live camera, never merely for app setup.
    func prepare() {
        desiredRunning = true
        authorization = AVCaptureDevice.authorizationStatus(for: .video)
        if authorization == .authorized {
            guard phase != .ready && phase != .configuring else { return }
            error = nil
            phase = .configuring
            worker.start()
            return
        }
        guard authorization == .notDetermined else {
            phase = .unavailable
            error = "Allow camera access in Settings to take a Pixel."
            return
        }
        guard !permissionRequestRunning else { return }
        permissionRequestRunning = true
        phase = .requestingPermission
        Task { [weak self] in
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard let self else { return }
            permissionRequestRunning = false
            authorization = AVCaptureDevice.authorizationStatus(for: .video)
            guard desiredRunning else { return }
            if allowed {
                phase = .configuring
                worker.start()
            } else {
                phase = .unavailable
                error = "Allow camera access in Settings to take a Pixel."
            }
        }
    }

    func start() { prepare() }

    /// Navigation/backgrounding cancels an unfinished capture. A completed
    /// `captured` item stays in memory for the composer until its owner releases it.
    func stop() {
        desiredRunning = false
        generation = UUID()
        phase = .idle
        isCapturing = false
        recordingRequested = false
        finishRecordingState()
        worker.stop()
    }

    func flip() {
        guard isReady, !isCapturing, !isRecording, !recordingRequested else { return }
        worker.flip()
    }

    func toggleFlash() {
        guard !isRecording else { return }
        flashEnabled.toggle()
        worker.setFlash(flashEnabled)
    }

    func capturePhoto() {
        guard isReady, !isRecording, !isCapturing, !recordingRequested else { return }
        error = nil
        isCapturing = true
        worker.capturePhoto()
    }

    func startRecording() {
        guard isReady, !isRecording, !isCapturing, !recordingRequested else { return }
        recordingRequested = true
        error = nil
        let expectedGeneration = generation
        Task { [weak self] in
            let status = AVCaptureDevice.authorizationStatus(for: .audio)
            let allowed: Bool
            if status == .authorized { allowed = true }
            else if status == .notDetermined { allowed = await Self.requestMicrophone() }
            else { allowed = false }
            guard let self, generation == expectedGeneration, desiredRunning, recordingRequested else { return }
            guard allowed else {
                recordingRequested = false
                error = "Allow microphone access in Settings to record a video with sound."
                return
            }
            worker.startRecording()
        }
    }

    private static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    func stopRecording() {
        recordingRequested = false
        worker.stopRecording()
    }

    func focus(at point: CGPoint) { worker.focus(at: point) }

    private func receive(_ event: CameraSessionWorker.Event) {
        switch event {
        case .phase(let next):
            guard desiredRunning else { return }
            phase = next
            if next == .interrupted || next == .unavailable { isCapturing = false }
        case .cameraPosition(let isFront):
            usingFrontCamera = isFront
        case .recordingStarted:
            guard desiredRunning else { worker.stop(); return }
            isRecording = true
            recordingSeconds = 0
            recordingStartedAt = Date()
            recordingTimer?.invalidate()
            recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let start = recordingStartedAt else { return }
                    recordingSeconds = min(15, Date().timeIntervalSince(start))
                }
            }
        case .recordingStopped:
            recordingRequested = false
            finishRecordingState()
        case .captured(let media):
            isCapturing = false
            recordingRequested = false
            finishRecordingState()
            guard desiredRunning else { return }
            captured = media
        case .failure(let message):
            isCapturing = false
            recordingRequested = false
            finishRecordingState()
            guard desiredRunning else { return }
            error = message
        }
    }

    private func finishRecordingState() {
        isRecording = false
        recordingTimer?.invalidate()
        recordingTimer = nil
        recordingStartedAt = nil
        recordingSeconds = 0
    }
}

struct CameraPreview: UIViewRepresentable {
    @ObservedObject var controller: CameraController

    func makeUIView(context: Context) -> CameraPreviewSurface {
        let view = CameraPreviewSurface()
        view.previewLayer.session = controller.session
        view.onFocus = { [weak controller] point in controller?.focus(at: point) }
        return view
    }

    func updateUIView(_ uiView: CameraPreviewSurface, context: Context) {
        if uiView.previewLayer.session !== controller.session {
            uiView.previewLayer.session = controller.session
        }
        uiView.configureConnection(mirrored: controller.usingFrontCamera)
    }
}

final class CameraPreviewSurface: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onFocus: ((CGPoint) -> Void)?
    private var mirrored = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        previewLayer.videoGravity = .resizeAspectFill
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(focus(_:))))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configureConnection(mirrored: Bool) {
        self.mirrored = mirrored
        guard let connection = previewLayer.connection else { return }
        if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = mirrored
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        configureConnection(mirrored: mirrored)
    }

    @objc private func focus(_ gesture: UITapGestureRecognizer) {
        let point = previewLayer.captureDevicePointConverted(fromLayerPoint: gesture.location(in: self))
        onFocus?(point)
    }
}
