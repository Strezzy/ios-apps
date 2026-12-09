import Foundation

enum CameraCaptureLimits {
    static let maximumRecordingSeconds: TimeInterval = 20
    static let maximumBytes = 20 * 1024 * 1024
}

/// One hold owns one identity. A microphone permission result from an earlier
/// hold must never authorize a newer hold or revive one that has ended.
struct CameraRecordingRequest {
    private(set) var id: UUID?
    private(set) var isHeld = false
    private(set) var isSubmitted = false
    var isBusy: Bool { id != nil }

    mutating func begin() -> UUID? {
        guard !isBusy else { return nil }
        let next = UUID()
        id = next
        isHeld = true
        isSubmitted = false
        return next
    }

    mutating func authorize(_ expected: UUID) -> Bool {
        guard id == expected, isHeld, !isSubmitted else { return false }
        isSubmitted = true
        return true
    }

    func canStart(_ expected: UUID) -> Bool {
        id == expected && isHeld && isSubmitted
    }

    /// A submitted recording stays busy until its file delegate finishes.
    /// An unsubmitted permission request is invalidated immediately.
    mutating func release() -> UUID? {
        isHeld = false
        if isSubmitted { return id }
        cancel()
        return nil
    }

    @discardableResult
    mutating func finish(_ expected: UUID) -> Bool {
        guard id == expected else { return false }
        cancel()
        return true
    }

    mutating func cancel() {
        id = nil
        isHeld = false
        isSubmitted = false
    }
}
