import AVFoundation
import QuartzCore

/// Rotation is camera-specific: a fixed 90-degree turn is incorrect for some
/// front sensors. The coordinator also needs the preview layer's real placement
/// in its window. AVFoundation delivers both angle observations on the main queue.
@MainActor
final class CameraRotationObserver {
    var onCaptureAngle: ((CGFloat, String) -> Void)?

    private var device: AVCaptureDevice?
    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var coordinator: AVCaptureDevice.RotationCoordinator?
    private var observations: [NSKeyValueObservation] = []

    func setDevice(_ device: AVCaptureDevice) {
        if self.device?.uniqueID == device.uniqueID {
            refresh()
            return
        }
        self.device = device
        rebuild()
    }

    func attach(_ layer: AVCaptureVideoPreviewLayer, recreate: Bool = false) {
        if previewLayer !== layer || recreate {
            previewLayer = layer
            rebuild()
        } else {
            refresh()
        }
    }

    func detach(_ layer: AVCaptureVideoPreviewLayer) {
        guard previewLayer === layer else { return }
        previewLayer = nil
        rebuild()
    }

    /// Reapply after a connection is created/replaced, and sample the capture
    /// angle immediately before the shutter submits work to the session queue.
    func refresh() {
        guard let coordinator, let device else { return }
        applyPreview(coordinator.videoRotationAngleForHorizonLevelPreview)
        onCaptureAngle?(coordinator.videoRotationAngleForHorizonLevelCapture, device.uniqueID)
    }

    private func rebuild() {
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        coordinator = nil
        guard let device else { return }

        let next = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        coordinator = next
        refresh()
        observations.append(next.observe(\.videoRotationAngleForHorizonLevelPreview, options: .new) { [weak self] source, change in
            guard let angle = change.newValue else { return }
            MainActor.assumeIsolated {
                guard let self, self.coordinator === source else { return }
                self.applyPreview(angle)
            }
        })
        observations.append(next.observe(\.videoRotationAngleForHorizonLevelCapture, options: .new) { [weak self] source, change in
            guard let angle = change.newValue else { return }
            MainActor.assumeIsolated {
                guard let self, self.coordinator === source, let currentDevice = self.device else { return }
                self.onCaptureAngle?(angle, currentDevice.uniqueID)
            }
        })
    }

    private func applyPreview(_ angle: CGFloat) {
        guard angle.isFinite, let connection = previewLayer?.connection else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = device?.position == .front
        }
        CATransaction.commit()
    }
}
