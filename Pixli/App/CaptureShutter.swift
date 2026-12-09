import SwiftUI
import UIKit

/// UIKit touch tracking keeps the hold alive until release, including a release
/// outside the circle. A cancelled touch never becomes a still photo.
struct CaptureShutter: UIViewRepresentable {
    let enabled: Bool
    let recording: Bool
    let onPressChanged: (Bool) -> Void
    let onPhoto: () -> Void
    let onHold: () -> Void
    let onRelease: () -> Void
    let onCancel: () -> Void
    let onAccessibleVideo: () -> Void

    func makeUIView(context: Context) -> ShutterControl {
        let control = ShutterControl()
        updateUIView(control, context: context)
        return control
    }

    func updateUIView(_ control: ShutterControl, context: Context) {
        control.onPressChanged = onPressChanged
        control.onPhoto = onPhoto
        control.onHold = onHold
        control.onRelease = onRelease
        control.onCancel = onCancel
        control.onAccessibleVideo = onAccessibleVideo
        control.isEnabled = enabled
        control.accessibilityLabel = recording ? "Stop recording" : "Take photo"
        control.accessibilityHint = "Press and hold to record up to twenty seconds of video."
        control.accessibilityValue = recording ? "Recording" : "Ready"
        control.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: recording ? "Stop video recording" : "Record video") { [weak control] _ in
                guard let control, control.isEnabled else { return false }
                control.onAccessibleVideo?()
                return true
            }
        ]
    }

    static func dismantleUIView(_ control: ShutterControl, coordinator: ()) { control.abort() }

    final class ShutterControl: UIControl {
        var onPressChanged: ((Bool) -> Void)?
        var onPhoto: (() -> Void)?
        var onHold: (() -> Void)?
        var onRelease: (() -> Void)?
        var onCancel: (() -> Void)?
        var onAccessibleVideo: (() -> Void)?
        private var press = ShutterPressState()
        private var holdWork: DispatchWorkItem?

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityIdentifier = "pixli.camera.shutter"
            isMultipleTouchEnabled = false
        }
        required init?(coder: NSCoder) { nil }

        override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
            guard isEnabled, press.begin() else { return false }
            onPressChanged?(true)
            let work = DispatchWorkItem { [weak self] in
                guard let self, press.holdThresholdPassed() else { return }
                onHold?()
            }
            holdWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
            return true
        }
        override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool { true }
        override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
            super.endTracking(touch, with: event)
            finish(cancelled: false)
        }
        override func cancelTracking(with event: UIEvent?) {
            super.cancelTracking(with: event)
            finish(cancelled: true)
        }
        override func accessibilityActivate() -> Bool {
            guard isEnabled else { return false }
            onPhoto?()
            return true
        }
        func abort() { finish(cancelled: true) }
        private func finish(cancelled: Bool) {
            holdWork?.cancel(); holdWork = nil
            let wasActive = press.phase != .idle
            let action = press.finish(cancelled: cancelled)
            if wasActive { onPressChanged?(false) }
            switch action {
            case .none: break
            case .photo: onPhoto?()
            case .stopVideo: onRelease?()
            case .cancelVideo: onCancel?()
            }
        }
    }
}
