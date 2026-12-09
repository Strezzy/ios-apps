import SwiftUI

/// Subscribe inside the native tab's content boundary. A capture must replace
/// the live camera and update the tab bar together, without recreating the tabs.
struct CameraFlowView: View {
    @ObservedObject var camera: CameraController
    @Binding var captureRecipientID: String?
    @Binding var captureAsStory: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onSettings: () -> Void
    let onFriends: () -> Void
    let onShutterInteraction: (Bool) -> Void
    let onSwipe: (CGSize) -> Void
    let onSent: (Bool) -> Void

    var body: some View {
        ZStack {
            if let media = camera.captured {
                PixelComposer(media: media, initialRecipientID: captureRecipientID,
                              initialStory: captureAsStory,
                              onDiscard: { camera.captured = nil }, onSent: onSent)
                    .id(media.id).transition(.opacity)
            } else {
                CameraPage(camera: camera, onSettings: onSettings, onFriends: onFriends,
                           onShutterInteraction: onShutterInteraction)
                    .contentShape(Rectangle())
                    .simultaneousGesture(DragGesture(minimumDistance: 36).onEnded { onSwipe($0.translation) })
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: camera.captured?.id)
        .toolbar(camera.captured != nil ? .hidden : .visible, for: .tabBar)
        .toolbarColorScheme(.dark, for: .tabBar)
    }
}
