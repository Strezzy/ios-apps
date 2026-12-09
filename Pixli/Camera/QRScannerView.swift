import AVFoundation
import Combine
import SwiftUI
import UIKit

/// A camera sheet that returns a scanned string. The caller validates the Pixli
/// contact payload before trusting it; the scanner never opens arbitrary URLs.
struct QRScannerView: View {
    let onCode: (String) -> Void
    let onCancel: () -> Void
    @StateObject private var scanner = QRScannerController()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            QRPreview(session: scanner.session, device: scanner.activeDevice).ignoresSafeArea()
            VStack(spacing: 24) {
                HStack {
                    Button(action: onCancel) {
                        Image(systemName: "xmark")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 48, height: 48)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Close scanner")
                    Spacer()
                }
                Spacer()
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 2, dash: [24, 12]))
                    .frame(width: 250, height: 250)
                    .accessibilityHidden(true)
                Text(scanner.error ?? "Scan their Pixli code")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .glassEffect(.regular)
                if scanner.permissionDenied {
                    Button("Open Settings") {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        UIApplication.shared.open(url)
                    }
                    .buttonStyle(.glass)
                }
                Spacer()
                Spacer().frame(height: 40)
            }
            .padding(24)
        }
        .preferredColorScheme(.dark)
        .onAppear { scanner.start() }
        .onDisappear { scanner.stop() }
        .onChange(of: scanner.code) { _, value in
            guard let value else { return }
            onCode(value)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { scanner.start() }
            else { scanner.stop() }
        }
    }
}

@MainActor
private final class QRScannerController: ObservableObject {
    @Published var code: String?
    @Published var error: String?
    @Published var permissionDenied = false
    @Published private(set) var isReady = false
    @Published private(set) var activeDevice: AVCaptureDevice?
    var session: AVCaptureSession { worker.session }
    private let worker = QRSessionWorker()
    private var desiredRunning = false
    private var requestingPermission = false

    init() {
        worker.onCode = { [weak self] code in
            Task { @MainActor [weak self] in
                guard let self, desiredRunning else { return }
                self.code = code
                stop()
            }
        }
        worker.onError = { [weak self] message in
            Task { @MainActor [weak self] in self?.error = message }
        }
        worker.onReady = { [weak self] device in
            Task { @MainActor [weak self] in
                self?.activeDevice = device
                self?.isReady = true
            }
        }
    }

    func start() {
        guard code == nil else { return }
        desiredRunning = true
        let authorization = AVCaptureDevice.authorizationStatus(for: .video)
        if authorization == .authorized {
            permissionDenied = false
            error = nil
            worker.start()
        } else if authorization == .notDetermined {
            guard !requestingPermission else { return }
            requestingPermission = true
            Task { [weak self] in
                let allowed = await AVCaptureDevice.requestAccess(for: .video)
                guard let self else { return }
                requestingPermission = false
                guard desiredRunning else { return }
                if allowed { worker.start() }
                else { permissionDenied = true; error = "Allow camera access to scan a Pixli code." }
            }
        } else {
            permissionDenied = true
            error = "Allow camera access to scan a Pixli code."
        }
    }

    func stop() { desiredRunning = false; isReady = false; worker.stop() }
}

private final class QRSessionWorker: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    var onCode: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onReady: ((AVCaptureDevice) -> Void)?
    private let queue = DispatchQueue(label: "app.pixli.qr", qos: .userInitiated)
    private var configured = false
    private var foundCode = false
    private var desiredRunning = false
    private var videoDevice: AVCaptureDevice?

    func start() {
        queue.async { [self] in
            desiredRunning = true
            do {
                if !configured { try configure() }
                guard !foundCode else { return }
                if !session.isRunning { session.startRunning() }
                if !session.isRunning { onError?("The camera is unavailable. Try entering their code instead.") }
                else if let videoDevice { onReady?(videoDevice) }
            } catch { onError?("The camera is unavailable. Try entering their code instead.") }
        }
    }

    func stop() {
        queue.async { [self] in
            desiredRunning = false
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure() throws {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw ScannerError.unavailable
        }
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureMetadataOutput()
        session.beginConfiguration()
        defer {
            if !configured {
                session.inputs.forEach(session.removeInput)
                session.outputs.forEach(session.removeOutput)
            }
            session.commitConfiguration()
        }
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        guard session.canAddInput(input) else { throw ScannerError.unavailable }
        session.addInput(input)
        videoDevice = device
        guard session.canAddOutput(output) else { throw ScannerError.unavailable }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: queue)
        guard output.availableMetadataObjectTypes.contains(.qr) else { throw ScannerError.unavailable }
        output.metadataObjectTypes = [.qr]
        configured = true
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard desiredRunning, !foundCode,
              let code = metadataObjects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first,
              code.utf8.count <= 16_384 else { return }
        foundCode = true
        onCode?(code)
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private enum ScannerError: Error { case unavailable }
}

private struct QRPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let device: AVCaptureDevice?

    func makeCoordinator() -> CameraRotationObserver { CameraRotationObserver() }

    func makeUIView(context: Context) -> CameraPreviewSurface {
        let view = CameraPreviewSurface()
        let rotation = context.coordinator
        view.onPreviewUpdate = { [weak rotation] layer, recreate in rotation?.attach(layer, recreate: recreate) }
        view.onPreviewDetached = { [weak rotation] layer in rotation?.detach(layer) }
        view.previewLayer.session = session
        if let device { rotation.setDevice(device) }
        rotation.attach(view.previewLayer)
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ uiView: CameraPreviewSurface, context: Context) {
        if uiView.previewLayer.session !== session { uiView.previewLayer.session = session }
        if let device { context.coordinator.setDevice(device) }
        context.coordinator.attach(uiView.previewLayer)
    }

    static func dismantleUIView(_ uiView: CameraPreviewSurface, coordinator: CameraRotationObserver) {
        uiView.detach()
    }
}
