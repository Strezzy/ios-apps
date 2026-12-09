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
        #if DEBUG && targetEnvironment(simulator)
        CaptureTouchDiagnostics.record("make", detail: String(describing: ObjectIdentifier(control)))
        #endif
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
        #if DEBUG && targetEnvironment(simulator)
        CaptureTouchDiagnostics.attach(control)
        #endif
        control.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: recording ? "Stop video recording" : "Record video") { [weak control] _ in
                guard let control, control.isEnabled else { return false }
                #if DEBUG && targetEnvironment(simulator)
                CaptureTouchDiagnostics.record("accessibleVideo")
                #endif
                control.onAccessibleVideo?()
                return true
            }
        ]
    }

    static func dismantleUIView(_ control: ShutterControl, coordinator: ()) {
        #if DEBUG && targetEnvironment(simulator)
        CaptureTouchDiagnostics.record("dismantle", detail: String(describing: ObjectIdentifier(control)))
        #endif
        control.abort()
    }

    final class ShutterControl: UIControl {
        var onPressChanged: ((Bool) -> Void)?
        var onPhoto: (() -> Void)?
        var onHold: (() -> Void)?
        var onRelease: (() -> Void)?
        var onCancel: (() -> Void)?
        var onAccessibleVideo: (() -> Void)?
        private var press = ShutterPressState()
        private var holdWork: DispatchWorkItem?
        #if DEBUG && targetEnvironment(simulator)
        private var diagnosticTouchStart: TimeInterval?
        private var diagnosticWallStart: TimeInterval?
        private weak var diagnosticTouch: UITouch?
        #endif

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
            #if DEBUG && targetEnvironment(simulator)
            CaptureTouchDiagnostics.record("begin", detail: "enabled=\(isEnabled) phase=\(press.phase) timestamp=\(touch.timestamp)")
            #endif
            guard isEnabled, press.begin() else {
                #if DEBUG && targetEnvironment(simulator)
                CaptureTouchDiagnostics.record("beginRejected")
                #endif
                return false
            }
            #if DEBUG && targetEnvironment(simulator)
            diagnosticTouchStart = touch.timestamp
            diagnosticWallStart = ProcessInfo.processInfo.systemUptime
            diagnosticTouch = touch
            #endif
            onPressChanged?(true)
            let work = DispatchWorkItem { [weak self] in
                guard let self, press.holdThresholdPassed() else { return }
                #if DEBUG && targetEnvironment(simulator)
                CaptureTouchDiagnostics.record("hold", detail: diagnosticTiming(touch: diagnosticTouch))
                #endif
                onHold?()
            }
            holdWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
            return true
        }
        override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool { true }
        override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
            #if DEBUG && targetEnvironment(simulator)
            CaptureTouchDiagnostics.record("end", detail: diagnosticTiming(touch: touch))
            #endif
            super.endTracking(touch, with: event)
            finish(cancelled: false)
        }
        override func cancelTracking(with event: UIEvent?) {
            #if DEBUG && targetEnvironment(simulator)
            CaptureTouchDiagnostics.record("cancel", detail: "event=\(event != nil) \(diagnosticTiming(touch: diagnosticTouch))")
            #endif
            super.cancelTracking(with: event)
            finish(cancelled: true)
        }
        override func accessibilityActivate() -> Bool {
            #if DEBUG && targetEnvironment(simulator)
            CaptureTouchDiagnostics.record("activate", detail: "enabled=\(isEnabled)")
            #endif
            guard isEnabled else { return false }
            onPhoto?()
            return true
        }
        func abort() {
            #if DEBUG && targetEnvironment(simulator)
            CaptureTouchDiagnostics.record("abort", detail: "phase=\(press.phase)")
            #endif
            finish(cancelled: true)
        }
        private func finish(cancelled: Bool) {
            holdWork?.cancel(); holdWork = nil
            let wasActive = press.phase != .idle
            let action = press.finish(cancelled: cancelled)
            #if DEBUG && targetEnvironment(simulator)
            CaptureTouchDiagnostics.record("finish", detail: "cancelled=\(cancelled) action=\(action) \(diagnosticTiming(touch: diagnosticTouch))")
            #endif
            if wasActive { onPressChanged?(false) }
            switch action {
            case .none: break
            case .photo: onPhoto?()
            case .stopVideo: onRelease?()
            case .cancelVideo: onCancel?()
            }
        }

        #if DEBUG && targetEnvironment(simulator)
        private func diagnosticTiming(touch: UITouch?) -> String {
            let touchElapsed = diagnosticTouchStart.flatMap { start in touch.map { $0.timestamp - start } }
            let wallElapsed = diagnosticWallStart.map { ProcessInfo.processInfo.systemUptime - $0 }
            let touchText = touchElapsed.map { String(format: "%.4f", $0) } ?? "nil"
            let wallText = wallElapsed.map { String(format: "%.4f", $0) } ?? "nil"
            return "touch=\(touchText)s wall=\(wallText)s phase=\(press.phase)"
        }
        #endif
    }
}

#if DEBUG && targetEnvironment(simulator)
/// Diagnostic metadata only: never changes capture actions or timing.
@MainActor
enum CaptureTouchDiagnostics {
    private static var counters: [String: Int] = [:]
    private static var events: [String] = []
    private static weak var control: CaptureShutter.ShutterControl?
    private static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("--ui-testing") }

    static func attach(_ value: CaptureShutter.ShutterControl) {
        guard enabled else { return }
        control = value
        refreshAccessibilityValue()
    }

    static func record(_ name: String, detail: String = "") {
        guard enabled else { return }
        counters[name, default: 0] += 1
        let event = detail.isEmpty ? name : "\(name)(\(detail))"
        events.append(event)
        if events.count > 24 { events.removeFirst(events.count - 24) }
        NSLog("[PixliCaptureTrace] %@", event)
        refreshAccessibilityValue()
    }

    private static func refreshAccessibilityValue() {
        guard let control else { return }
        let state = control.accessibilityLabel == "Stop recording" ? "Recording" : "Ready"
        let counts = counters.keys.sorted().map { "\($0)=\(counters[$0] ?? 0)" }.joined(separator: ",")
        control.accessibilityValue = "\(state) | trace \(counts) | \(events.joined(separator: " > "))"
    }
}
#endif
