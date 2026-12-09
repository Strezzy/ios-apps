import Foundation

/// One touch produces a photo or a movie, never both.
struct ShutterPressState {
    enum Phase: Equatable { case idle, pressed, holding }
    enum Action: Equatable { case none, photo, stopVideo, cancelVideo }
    private(set) var phase: Phase = .idle

    mutating func begin() -> Bool {
        guard phase == .idle else { return false }
        phase = .pressed
        return true
    }

    mutating func holdThresholdPassed() -> Bool {
        guard phase == .pressed else { return false }
        phase = .holding
        return true
    }

    mutating func finish(cancelled: Bool) -> Action {
        defer { phase = .idle }
        switch phase {
        case .idle: return .none
        case .pressed: return cancelled ? .none : .photo
        case .holding: return cancelled ? .cancelVideo : .stopVideo
        }
    }
}
