import SwiftUI
import Photos

struct PixelViewer: View {
    @EnvironmentObject private var store: PixelStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isSceneCaptured) private var isCaptured
    let pixel: StoredPixel
    var onClose: (() -> Void)? = nil
    @State private var payload: PixelPayload?
    @State private var deadline: Date?
    @State private var expirationTask: Task<Void, Never>?
    @State private var error: String?
    @State private var toast: String?
    @State private var finished = false
    @State private var saving = false
    @State private var showDelete = false
    private var protectsSession: Bool { !pixel.lifetime.isPermanent || pixel.isStory }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let payload, scenePhase == .active, !isCaptured || !protectsSession {
                MediaSurface(data: payload.data, kind: payload.kind, filename: payload.filename,
                             playing: scenePhase == .active && !isCaptured,
                             onReady: startTimer)
                    .privacySensitive().accessibilityIdentifier("pixli.viewer.media")
            } else if let error {
                ContentUnavailableView("Pixel unavailable", systemImage: "sparkles", description: Text(error)).foregroundStyle(.white)
            } else if isCaptured {
                Text("Stop screen sharing or recording to view this Pixel.")
                    .font(.title2.weight(.semibold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center).padding(.horizontal, 32)
            } else { ProgressView().tint(.white) }
            VStack {
                HStack(alignment: .top) {
                    GlassIconButton(symbol: "xmark", label: "Close Pixel", tint: .white, action: close)
                        .accessibilityIdentifier("pixli.viewer.close")
                    VStack(alignment: .leading, spacing: 4) {
                        Text(pixel.senderName).font(.subheadline.weight(.semibold))
                        Text(pixel.isStory ? "Story · 24 hours" : pixel.lifetime.title).font(.caption).foregroundStyle(.white.opacity(0.65))
                    }.foregroundStyle(.white).padding(.top, 7)
                    Spacer()
                    if pixel.lifetime.isPermanent && !pixel.isStory && payload != nil {
                        GlassIconButton(symbol: saving ? "hourglass" : "arrow.down.to.line", label: "Save original", tint: .white) { saveOriginal() }
                            .disabled(saving).accessibilityIdentifier("pixli.viewer.download")
                    } else if let deadline, let seconds = pixel.lifetime.seconds {
                        TimelineView(.periodic(from: .now, by: 0.1)) { context in
                            ZStack {
                                Circle().stroke(.white.opacity(0.2), lineWidth: 2)
                                Circle().trim(from: 0, to: min(1, max(0, deadline.timeIntervalSince(context.date) / seconds)))
                                    .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                                Text("\(max(0, Int(ceil(deadline.timeIntervalSince(context.date)))))")
                                    .font(.system(.caption, design: .rounded).weight(.semibold)).foregroundStyle(.white)
                            }.frame(width: 38, height: 38)
                        }.padding(.top, 3)
                    }
                }.padding(.horizontal, 20).padding(.top, 12)
                Spacer()
                if let toast {
                    Text(toast).font(.subheadline.weight(.medium)).foregroundStyle(.white)
                        .padding(.horizontal, 20).padding(.vertical, 12).pixliGlass(in: Capsule()).padding(.bottom, 12)
                }
                HStack {
                    Text(pixel.lifetime.isPermanent ? (pixel.isStory ? "Expires after 24 hours" : "Keep it as long as you like") : "Swipe down to close")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    if pixel.lifetime.isPermanent {
                        GlassIconButton(symbol: "trash", label: "Delete Pixel", tint: .white, size: 40) { showDelete = true }
                    }
                }.padding(.horizontal, 25).padding(.bottom, 22)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .gesture(DragGesture(minimumDistance: 35).onEnded { value in if value.translation.height > 60 { close() } })
        .task {
            guard payload == nil, !finished else { return }
            guard !isCaptured || !protectsSession else { error = "Stop screen sharing or recording before opening a disappearing Pixel."; return }
            do {
                payload = try store.beginViewing(pixel.id)
                // Story expiry is absolute, even when a damaged video never presents a frame.
                if pixel.isStory { startTimer() }
            }
            catch { self.error = error.localizedDescription; store.lastError = error.localizedDescription }
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active && protectsSession { close() } }
        .onChange(of: isCaptured) { _, captured in if captured && protectsSession { close() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in
            // iOS posts this after capture; this notice cannot alter the screenshot.
            if !pixel.lifetime.isPermanent { toast = "Screenshot detected" }
        }
        .onDisappear { finish() }
        .confirmationDialog("Delete this Pixel?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                do { try store.delete(pixel.id); close() }
                catch { store.lastError = error.localizedDescription; close() }
            }
        } message: { Text("This removes your copy from Pixli. Copies saved outside the app are separate.") }
    }

    private func startTimer() {
        guard deadline == nil, !finished, let payload else { return }
        let duration = payload.isStory ? payload.expiresAt.timeIntervalSinceNow : payload.lifetime.seconds
        guard let duration else { return }
        let seconds = max(0, duration)
        deadline = Date().addingTimeInterval(seconds)
        expirationTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            close()
        }
    }
    private func close() {
        finish()
        if let onClose { onClose() } else { dismiss() }
    }
    private func finish() {
        guard !finished else { return }; finished = true
        expirationTask?.cancel(); expirationTask = nil
        if payload != nil {
            do { try store.finishViewing(pixel.id) }
            catch { self.error = error.localizedDescription; store.lastError = error.localizedDescription }
        }
        payload = nil
        if pixel.isStory {
            do { try store.purgeExpired() } catch { store.lastError = error.localizedDescription }
        }
    }
    private func saveOriginal() {
        guard let payload, payload.lifetime.isPermanent, !payload.isStory else { return }
        saving = true
        Task { @MainActor in
            defer { saving = false }
            let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard authorization == .authorized || authorization == .limited else { toast = "Allow Photos access in Settings to save."; return }
            do {
                if payload.kind == .photo {
                    try await PHPhotoLibrary.shared().performChanges {
                        let request = PHAssetCreationRequest.forAsset()
                        let options = PHAssetResourceCreationOptions(); options.originalFilename = payload.filename
                        request.addResource(with: .photo, data: payload.data, options: options)
                    }
                } else if payload.kind == .video {
                    try await PHPhotoLibrary.shared().performChanges {
                        let request = PHAssetCreationRequest.forAsset()
                        let options = PHAssetResourceCreationOptions(); options.originalFilename = payload.filename
                        request.addResource(with: .video, data: payload.data, options: options)
                    }
                } else { toast = "Text Pixels don't have an image to download."; return }
                toast = "Original saved"; PixliTheme.haptic()
            } catch { toast = error.localizedDescription }
        }
    }
}
