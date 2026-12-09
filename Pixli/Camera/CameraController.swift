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
    @Published private(set) var isRecordingRequested = false
    @Published private(set) var isRecordingBusy = false
    @Published private(set) var isCapturing = false
    @Published private(set) var flashEnabled = false
    @Published private(set) var usingFrontCamera = false
    @Published private(set) var recordingSeconds: Double = 0
    @Published var captured: CapturedMedia?

    static let maximumRecordingDuration = CameraCaptureLimits.maximumRecordingSeconds
    var session: AVCaptureSession { worker.session }
    var isReady: Bool { phase == .ready && activeDevice != nil }

    private let worker = CameraSessionWorker()
    private let rotation = CameraRotationObserver()
    private var activeDevice: AVCaptureDevice?
    private var photoRequestID: UUID?
    private var desiredRunning = false
    private var permissionRequestRunning = false
    private var recordingRequest = CameraRecordingRequest()
    private var recordingPermissionTask: Task<Void, Never>?
    private var recordingTimer: Timer?
    private var recordingStartedAt: Date?

    init() {
        rotation.onCaptureAngle = { [weak worker] angle, deviceID in
            worker?.setCaptureRotation(angle, deviceID: deviceID)
        }
        worker.onEvent = { [weak self] event in
            // Preserve the session queue's event order across camera switches
            // and file-delegate completions.
            DispatchQueue.main.async { [weak self] in self?.receive(event) }
        }
    }

    deinit {
        recordingPermissionTask?.cancel()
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
        phase = .idle
        photoRequestID = nil
        isCapturing = false
        clearRecordingRequest()
        worker.stop()
    }

    /// Touch cancellation discards an unfinished photo/movie while keeping the
    /// preview alive. Navigation can use stop(), which also stops the session.
    func cancelCapture() {
        photoRequestID = nil
        isCapturing = false
        clearRecordingRequest()
        worker.cancelCapture()
    }

    func flip() {
        guard isReady, !isCapturing, !isRecordingBusy else { return }
        worker.flip()
    }

    func toggleFlash() {
        guard !isRecordingBusy else { return }
        flashEnabled.toggle()
        worker.setFlash(flashEnabled)
    }

    func capturePhoto() {
        guard isReady, !isCapturing, !isRecordingBusy else { return }
        error = nil
        let requestID = UUID()
        photoRequestID = requestID
        isCapturing = true
        rotation.refresh()
        worker.capturePhoto(requestID: requestID)
    }

    func startRecording() {
        guard isReady, !isCapturing, let requestID = recordingRequest.begin() else { return }
        updateRecordingFlags()
        error = nil
        recordingPermissionTask = Task { [weak self] in
            let status = AVCaptureDevice.authorizationStatus(for: .audio)
            let allowed: Bool
            if status == .authorized { allowed = true }
            else if status == .notDetermined { allowed = await Self.requestMicrophone() }
            else { allowed = false }
            guard !Task.isCancelled, let self, desiredRunning,
                  recordingRequest.id == requestID, recordingRequest.isHeld else { return }
            guard allowed else {
                recordingRequest.finish(requestID)
                updateRecordingFlags()
                error = "Allow microphone access in Settings to record a video with sound."
                return
            }
            guard recordingRequest.authorize(requestID) else { return }
            updateRecordingFlags()
            rotation.refresh()
            worker.startRecording(requestID: requestID)
        }
    }

    private static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    func stopRecording() {
        recordingPermissionTask?.cancel()
        recordingPermissionTask = nil
        let requestID = recordingRequest.release()
        updateRecordingFlags()
        if let requestID { worker.stopRecording(requestID: requestID) }
    }

    func focus(at point: CGPoint) { worker.focus(at: point) }

    func attachPreview(_ layer: AVCaptureVideoPreviewLayer, recreate: Bool = false) {
        if layer.session !== session { layer.session = session }
        rotation.attach(layer, recreate: recreate)
    }

    func detachPreview(_ layer: AVCaptureVideoPreviewLayer) { rotation.detach(layer) }

    private func receive(_ event: CameraSessionWorker.Event) {
        switch event {
        case .phase(let next):
            guard desiredRunning else { return }
            phase = next
            if next == .ready { rotation.refresh() }
            if next == .interrupted || next == .unavailable {
                photoRequestID = nil
                isCapturing = false
                clearRecordingRequest()
            }
        case .cameraDevice(let device):
            activeDevice = device
            usingFrontCamera = device.position == .front
            rotation.setDevice(device)
        case .recordingStarted(let requestID):
            guard desiredRunning, recordingRequest.canStart(requestID) else {
                worker.stopRecording(requestID: requestID)
                return
            }
            isRecording = true
            recordingSeconds = 0
            recordingStartedAt = Date()
            recordingTimer?.invalidate()
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let start = recordingStartedAt else { return }
                    recordingSeconds = min(CameraCaptureLimits.maximumRecordingSeconds, Date().timeIntervalSince(start))
                }
            }
            recordingTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        case .recordingFinished(let requestID, let media, let message):
            guard recordingRequest.finish(requestID) else { return }
            updateRecordingFlags()
            finishRecordingState()
            guard desiredRunning else { return }
            if let media { captured = media }
            if let message { error = message }
        case .photoFinished(let requestID, let media, let message):
            guard photoRequestID == requestID else { return }
            photoRequestID = nil
            isCapturing = false
            guard desiredRunning else { return }
            if let media { captured = media }
            if let message { error = message }
        case .failure(let message):
            photoRequestID = nil
            isCapturing = false
            clearRecordingRequest()
            guard desiredRunning else { return }
            error = message
        }
    }

    private func updateRecordingFlags() {
        isRecordingRequested = recordingRequest.isHeld
        isRecordingBusy = recordingRequest.isBusy
    }

    private func clearRecordingRequest() {
        recordingPermissionTask?.cancel()
        recordingPermissionTask = nil
        recordingRequest.cancel()
        updateRecordingFlags()
        finishRecordingState()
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
        view.onPreviewUpdate = { [weak controller] layer, recreate in controller?.attachPreview(layer, recreate: recreate) }
        view.onPreviewDetached = { [weak controller] layer in controller?.detachPreview(layer) }
        controller.attachPreview(view.previewLayer)
        view.onFocus = { [weak controller] point in controller?.focus(at: point) }
        return view
    }

    func updateUIView(_ uiView: CameraPreviewSurface, context: Context) {
        controller.attachPreview(uiView.previewLayer)
    }

    static func dismantleUIView(_ uiView: CameraPreviewSurface, coordinator: ()) {
        uiView.detach()
    }
}

final class CameraPreviewSurface: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onFocus: ((CGPoint) -> Void)?
    var onPreviewUpdate: ((AVCaptureVideoPreviewLayer, Bool) -> Void)?
    var onPreviewDetached: ((AVCaptureVideoPreviewLayer) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        previewLayer.videoGravity = .resizeAspectFill
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(focus(_:))))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // The angle depends on the layer's real window hierarchy; recreate the
        // coordinator after the view is attached, rather than trusting its
        // initial value from makeUIView before it had a window.
        onPreviewUpdate?(previewLayer, true)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        onPreviewUpdate?(previewLayer, false)
    }

    func detach() {
        onPreviewDetached?(previewLayer)
        onPreviewUpdate = nil
        onPreviewDetached = nil
        onFocus = nil
        previewLayer.session = nil
    }

    @objc private func focus(_ gesture: UITapGestureRecognizer) {
        let point = previewLayer.captureDevicePointConverted(fromLayerPoint: gesture.location(in: self))
        onFocus?(point)
    }
}
