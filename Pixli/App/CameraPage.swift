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
    @State private var selection: PhotosPickerItem?
    @State private var importing = false
    @State private var importError: String?
    @State private var videoMode = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(controller: camera).ignoresSafeArea()
            if camera.phase != .ready && !camera.isRecording { unavailable }
            LinearGradient(colors: [.black.opacity(0.4), .clear, .clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack {
                    Button(action: onSettings) {
                        Image("PixliMark").resizable().scaledToFill().frame(width: 43, height: 43).clipShape(Circle())
                    }.accessibilityLabel("Profile and settings").accessibilityIdentifier("pixli.settings")
                    Spacer()
                    Text("pixli").font(.system(size: 25, weight: .bold, design: .rounded)).tracking(-1).foregroundStyle(.white)
                    Spacer()
                    GlassIconButton(symbol: "person.badge.plus", label: "Add a friend", tint: .white, size: 43, action: onFriends)
                }.padding(.horizontal, 22).padding(.top, 14)
                HStack {
                    Spacer()
                    GlassIconButton(symbol: camera.flashEnabled ? "bolt.fill" : "bolt.slash", label: "Toggle flash",
                                    tint: camera.flashEnabled ? .yellow : .white) { camera.toggleFlash() }
                }.padding(.trailing, 22).padding(.top, 30)
                Spacer()
                if camera.isRecording {
                    Text(String(format: "00:%02d", Int(camera.recordingSeconds)))
                        .font(.system(.subheadline, design: .monospaced).weight(.medium))
                        .foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.red, in: Capsule()).padding(.bottom, 18)
                }
                HStack(spacing: 6) {
                    modeButton("Photo", value: false)
                    modeButton("Video", value: true)
                }.padding(4).pixliGlass(in: Capsule()).padding(.bottom, 18)
                HStack(spacing: 40) {
                    PhotosPicker(selection: $selection, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
                        Image(systemName: "photo.on.rectangle.angled").font(.system(size: 21))
                            .frame(width: 50, height: 50).foregroundStyle(.white)
                    }.buttonStyle(.plain).pixliGlass(in: Circle(), interactive: true)
                        .accessibilityLabel("Choose a photo or video").disabled(camera.isRecording || importing)
                    Button(action: capture) {
                        ZStack {
                            Circle().stroke(.white.opacity(0.96), lineWidth: 3).frame(width: 80, height: 80)
                            if camera.isRecording {
                                RoundedRectangle(cornerRadius: 8).fill(.red).frame(width: 30, height: 30)
                            } else {
                                Circle().fill(videoMode ? .red : .white).frame(width: 66, height: 66)
                            }
                        }.contentShape(Circle())
                    }.buttonStyle(.plain).accessibilityLabel(camera.isRecording ? "Stop recording" : (videoMode ? "Record video" : "Take photo"))
                        .accessibilityIdentifier("pixli.camera.shutter").disabled(importing)
                    GlassIconButton(symbol: "arrow.triangle.2.circlepath.camera", label: "Switch camera", tint: .white, size: 50) { camera.flip() }
                        .disabled(camera.isRecording)
                }
                Text(videoMode ? "Up to 15 seconds" : "")
                    .font(.caption2).foregroundStyle(.white.opacity(0.6)).frame(height: 23).padding(.top, 7)
                Color.clear.frame(height: 84)
            }
            if importing { ProgressView().tint(.white).padding(24).pixliGlass(in: RoundedRectangle(cornerRadius: 20)) }
        }
        .onChange(of: selection) { _, item in if let item { importItem(item) } }
        .alert("Couldn't open media", isPresented: Binding(get: { importError != nil || camera.error != nil }, set: { if !$0 { importError = nil; camera.error = nil } })) {
            Button("OK") { importError = nil; camera.error = nil }
        } message: { Text(importError ?? camera.error ?? "Please try again.") }
    }

    private var unavailable: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.aperture").font(.system(size: 64, weight: .ultraLight)).foregroundStyle(PixliTheme.cyan.opacity(0.7))
            if camera.authorization == .denied || camera.authorization == .restricted {
                Text("Let Pixli use your camera").font(.headline).foregroundStyle(.white)
                Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                    .buttonStyle(.glass)
            } else {
                Text(camera.phase == .unavailable ? "Camera unavailable" : "Your next Pixel starts here")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.6))
            }
        }.offset(y: -35)
    }
    private func modeButton(_ title: String, value: Bool) -> some View {
        Button { videoMode = value; PixliTheme.haptic() } label: {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(videoMode == value ? 1 : 0.55))
                .padding(.horizontal, 19).padding(.vertical, 9)
                .background(videoMode == value ? .white.opacity(0.16) : .clear, in: Capsule())
        }.buttonStyle(.plain).disabled(camera.isRecording)
    }
    private func capture() {
        PixliTheme.haptic()
        if videoMode { camera.isRecording ? camera.stopRecording() : camera.startRecording() }
        else { camera.capturePhoto() }
    }
    private func importItem(_ item: PhotosPickerItem) {
        importing = true
        Task { @MainActor in
            defer { importing = false; selection = nil }
            do {
                let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
                guard let imported = try await item.loadTransferable(type: ImportedPixelMedia.self) else { throw CocoaError(.fileReadCorruptFile) }
                let data = imported.data
                guard data.count <= 20 * 1024 * 1024 else { throw ImportError.tooLarge }
                let type = item.supportedContentTypes.first
                let ext = type?.preferredFilenameExtension ?? (isVideo ? "mov" : "jpg")
                camera.captured = CapturedMedia(data: data, kind: isVideo ? .video : .photo, filename: "Pixel.\(ext)", thumbnail: nil)
            } catch { importError = error.localizedDescription }
        }
    }
    private enum ImportError: LocalizedError { case tooLarge; var errorDescription: String? { "This first version supports Pixels up to 20 MB. Choose a smaller photo or a shorter video." } }
}
