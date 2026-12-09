import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation
import CoreTransferable

struct ImportedPixelMedia: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in try read(received.file) }
        FileRepresentation(importedContentType: .movie) { received in try read(received.file) }
    }
    private static func read(_ url: URL) throws -> ImportedPixelMedia {
        let maximum = PixelPayload.maximumMediaBytes
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let size, size <= maximum else { throw PixliError.tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximum + 1) ?? Data()
        guard !data.isEmpty, data.count <= maximum else { throw PixliError.tooLarge }
        return ImportedPixelMedia(data: data)
    }
}

struct CameraPage: View {
    @ObservedObject var camera: CameraController
    let onSettings: () -> Void
    let onFriends: () -> Void
    var onShutterInteraction: (Bool) -> Void = { _ in }
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: PhotosPickerItem?
    @State private var importing = false
    @State private var importTask: Task<Void, Never>?
    @State private var importID: UUID?
    @State private var importError: String?
    @State private var pressed = false

    private var recording: Bool { camera.isRecording || camera.isRecordingRequested }
    private var canPress: Bool {
        pressed || recording || (!importing && !camera.isCapturing && !camera.isRecordingBusy)
    }
    private var usesPreviewFixture: Bool {
        #if DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("--ui-testing")
        #else
        false
        #endif
    }

    var body: some View {
        ZStack {
            if !usesPreviewFixture && camera.phase != .ready && !recording { unavailable }
            VStack(spacing: 0) {
                HStack {
                    Button(action: onSettings) {
                        Image("PixliMark").resizable().scaledToFill()
                            .frame(width: 43, height: 43).clipShape(Circle())
                    }.accessibilityLabel("Profile and settings").accessibilityIdentifier("pixli.settings")
                        .disabled(camera.isRecordingBusy)
                    Spacer()
                    Text("pixli").font(.system(size: 25, weight: .bold, design: .rounded))
                        .tracking(-1).foregroundStyle(.white)
                    Spacer()
                    GlassIconButton(symbol: "person.badge.plus", label: "Add a friend",
                                    tint: .white, size: 43, action: onFriends)
                        .disabled(camera.isRecordingBusy)
                }.padding(.horizontal, 22).padding(.top, 14)
                HStack {
                    Spacer()
                    GlassIconButton(symbol: camera.flashEnabled ? "bolt.fill" : "bolt.slash",
                                    label: "Toggle flash", tint: camera.flashEnabled ? .yellow : .white) {
                        camera.toggleFlash()
                    }.disabled(camera.isRecordingBusy)
                }.padding(.trailing, 22).padding(.top, 26)
                Spacer()
                if recording {
                    Text(String(format: "00:%02d / 00:20", Int(camera.recordingSeconds)))
                        .font(.system(.subheadline, design: .monospaced).weight(.medium))
                        .foregroundStyle(.white).padding(.horizontal, 15).padding(.vertical, 9)
                        .background(.red.opacity(0.85), in: Capsule()).padding(.bottom, 22)
                        .accessibilityIdentifier("pixli.camera.recording")
                }
                HStack(spacing: 42) {
                    PhotosPicker(selection: $selection, matching: .any(of: [.images, .videos]),
                                 preferredItemEncoding: .current) {
                        Image(systemName: "photo.on.rectangle.angled").font(.system(size: 21))
                            .frame(width: 50, height: 50).foregroundStyle(.white)
                    }.buttonStyle(.plain).pixliGlass(in: Circle(), interactive: true)
                        .accessibilityLabel("Choose a photo or video")
                        .disabled(camera.isRecordingBusy || camera.isCapturing || importing)
                    shutter
                    GlassIconButton(symbol: "arrow.triangle.2.circlepath.camera", label: "Switch camera",
                                    tint: .white, size: 50) { camera.flip() }
                        .disabled(camera.isRecordingBusy || camera.isCapturing)
                        .accessibilityIdentifier("pixli.camera.flip")
                }
                Text(recording ? "Release to finish" : "Hold for video")
                    .font(.caption2).foregroundStyle(.white.opacity(0.65))
                    .padding(.top, 15).padding(.bottom, 17)
            }
            if importing {
                ProgressView().tint(.white).padding(24).pixliGlass(in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            GeometryReader { proxy in
                ZStack {
                    preview.accessibilityIdentifier("pixli.camera.preview")
                    LinearGradient(colors: [.black.opacity(0.38), .clear, .clear, .black.opacity(0.48)],
                                   startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
            }
            .ignoresSafeArea(.container)
        }
        .background(Color.black.ignoresSafeArea(.container))
        .onChange(of: selection) { _, item in if let item { importItem(item) } }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { cancelTouch(); cancelImport() }
        }
        .onDisappear {
            cancelImport()
            pressed = false; onShutterInteraction(false)
            if camera.captured == nil { camera.cancelCapture() }
        }
        .alert("Camera update", isPresented: Binding(get: { importError != nil || camera.error != nil },
                                                   set: { if !$0 { importError = nil; camera.error = nil } })) {
            Button("OK") { importError = nil; camera.error = nil }
        } message: { Text(importError ?? camera.error ?? "Please try again.") }
    }

    @ViewBuilder private var preview: some View {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            // An explicit simulator fixture makes edge coverage inspectable.
            Image(uiImage: diagnosticFixtureImage()).resizable().scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped().accessibilityHidden(true)
        } else { CameraPreview(controller: camera) }
        #else
        CameraPreview(controller: camera)
        #endif
    }

    #if DEBUG && targetEnvironment(simulator)
    private func diagnosticFixtureImage() -> UIImage {
        let start = ProcessInfo.processInfo.systemUptime
        let image = UIImage(data: PreviewFixtures.imageData())!
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        CaptureTouchDiagnostics.record("previewRender", detail: String(format: "wall=%.4fs", elapsed))
        return image
    }
    #endif

    private var shutter: some View {
        ZStack {
            Circle().fill(.black.opacity(0.12)).frame(width: 86, height: 86)
            Circle().stroke(.white.opacity(0.96), lineWidth: 3).frame(width: 80, height: 80)
            if recording {
                RoundedRectangle(cornerRadius: 9).fill(.red).frame(width: 31, height: 31)
                Circle().trim(from: 0, to: min(1, max(0, camera.recordingSeconds / 20)))
                    .stroke(PixliTheme.cyan, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 91, height: 91)
            } else if camera.isCapturing || camera.isRecordingBusy {
                ProgressView().tint(.white)
            } else { Circle().fill(.white).frame(width: 65, height: 65) }
            CaptureShutter(enabled: canPress, recording: recording,
                onPressChanged: { value in
                    pressed = value; onShutterInteraction(value)
                    if value { PixliTheme.haptic() }
                }, onPhoto: photo,
                onHold: { PixliTheme.haptic(); camera.startRecording() },
                onRelease: { camera.stopRecording() },
                onCancel: cancelTouch,
                onAccessibleVideo: {
                    if recording { camera.stopRecording() } else { camera.startRecording() }
                })
                .frame(width: 96, height: 96)
        }
        .frame(width: 96, height: 96)
        .scaleEffect(pressed ? 1.08 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: pressed)
    }

    private var unavailable: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.aperture").font(.system(size: 54, weight: .ultraLight))
                .foregroundStyle(.white.opacity(0.72))
            if camera.authorization == .denied || camera.authorization == .restricted {
                Text("Let Pixli use your camera").font(.headline).foregroundStyle(.white)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }.buttonStyle(.glass)
            } else {
                Text(camera.phase == .unavailable ? "Camera unavailable" : "Camera preview")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.65))
            }
        }.offset(y: -35).allowsHitTesting(camera.authorization == .denied || camera.authorization == .restricted)
    }

    private func photo() {
        #if DEBUG && targetEnvironment(simulator)
        CaptureTouchDiagnostics.record("photo", detail: "recording=\(recording) captured=\(camera.captured != nil)")
        #endif
        if recording { camera.stopRecording(); return }
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            camera.captured = CapturedMedia(data: PreviewFixtures.imageData(), kind: .photo,
                                            filename: "Test-Capture.png", thumbnail: nil)
            CaptureTouchDiagnostics.record("assigned", detail: "captured=\(camera.captured?.id.uuidString ?? "nil")")
            return
        }
        #endif
        camera.capturePhoto()
    }

    private func cancelTouch() {
        #if DEBUG && targetEnvironment(simulator)
        CaptureTouchDiagnostics.record("cameraCancel", detail: "captured=\(camera.captured != nil)")
        #endif
        pressed = false; onShutterInteraction(false)
        if camera.captured == nil { camera.cancelCapture() }
    }

    private func importItem(_ item: PhotosPickerItem) {
        cancelImport()
        let token = UUID()
        importID = token
        importing = true
        importTask = Task { @MainActor in
            defer {
                if importID == token {
                    importing = false; selection = nil; importID = nil; importTask = nil
                }
            }
            do {
                let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
                guard let imported = try await item.loadTransferable(type: ImportedPixelMedia.self) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                guard !Task.isCancelled, importID == token, scenePhase == .active else { return }
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? (isVideo ? "mov" : "jpg")
                camera.captured = CapturedMedia(data: imported.data, kind: isVideo ? .video : .photo,
                                               filename: "Pixel.\(ext)", thumbnail: nil)
            } catch {
                guard !Task.isCancelled, importID == token else { return }
                importError = error.localizedDescription
            }
        }
    }

    private func cancelImport() {
        importID = nil
        importTask?.cancel(); importTask = nil
        importing = false; selection = nil
    }
}
