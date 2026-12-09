import SwiftUI
import UIKit

struct ChatConversationView: View {
    @EnvironmentObject private var store: PixelStore
    @EnvironmentObject private var messenger: Messenger
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let thread: ChatThreadSummary
    @Binding var draft: String
    let onBack: () -> Void
    let onOpen: (StoredPixel) -> Void
    let onCamera: () -> Void
    @State private var sending = false
    @State private var error: String?
    @FocusState private var inputFocused: Bool
    private let bottomID = "chat-bottom"
    private var pixels: [StoredPixel] {
        ChatThreads.messages(threadID: thread.id, identityID: store.identity.id, pixels: store.pixels)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    if pixels.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: thread.isSelf ? "bubble.left.and.text.bubble.right" : "bubble.left")
                                .font(.system(size: 31, weight: .light)).foregroundStyle(PixliTheme.cyan)
                            Text(thread.isSelf ? "Your own conversation" : "Say hello")
                                .font(.headline)
                            Text(thread.isSelf ? "Send yourself a photo, video or text Pixel." : "Your Pixels appear here.")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }.frame(maxWidth: .infinity).padding(.horizontal, 30).padding(.top, 60)
                    }
                    LazyVStack(spacing: 18) {
                        ForEach(Array(pixels.enumerated()), id: \.element.id) { index, pixel in
                            if index == 0 || !Calendar.current.isDate(pixel.createdAt, inSameDayAs: pixels[index - 1].createdAt) {
                                Text(dayTitle(pixel.createdAt)).font(.caption2.weight(.medium)).foregroundStyle(.tertiary)
                                    .frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, 4)
                            }
                            ChatPixelBubble(pixel: pixel, isMine: thread.isSelf || pixel.outgoing) {
                                guard ChatThreads.canOpen(pixel) else { return }
                                inputFocused = false
                                onOpen(pixel)
                            }
                        }
                        Color.clear.frame(height: 1).id(bottomID)
                    }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 14)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .defaultScrollAnchor(.bottom)
                .onChange(of: pixels.count) { _, _ in scrollToBottom(proxy) }
                .onChange(of: inputFocused) { _, active in if active { scrollToBottom(proxy) } }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .onDisappear { inputFocused = false }
        .alert("Couldn't send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private var header: some View {
        HStack(spacing: 12) {
            GlassIconButton(symbol: "chevron.left", label: "Back to chats", size: 40) { inputFocused = false; onBack() }
                .accessibilityIdentifier("pixli.chat.back")
            PixliAvatar(name: thread.title, size: 39, isSelf: thread.isSelf,
                        imageData: thread.isSelf ? store.identity.avatarJPEG : thread.friend?.card.avatarJPEG)
            VStack(alignment: .leading, spacing: 3) {
                Text(thread.title).font(.headline).lineLimit(1)
                    .accessibilityIdentifier("pixli.conversation.\(thread.id)")
                Text(thread.isSelf ? "You" : (messenger.connectedIDs.contains(thread.id) ? "Connected nearby" : "Pixels stay queued until delivery"))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 14)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            GlassIconButton(symbol: "camera.fill", label: thread.isSelf ? "Send a photo or video to My chat" : "Send a photo or video", tint: PixliTheme.cyan, size: 45) {
                inputFocused = false
                onCamera()
            }.accessibilityIdentifier("pixli.chat.camera")
            TextField(thread.isSelf ? "Message yourself" : "Send a Pixel", text: $draft, axis: .vertical)
                .lineLimit(1...5).font(.body).focused($inputFocused).submitLabel(.send)
                .onSubmit(sendText)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .pixliGlass(in: RoundedRectangle(cornerRadius: 24), interactive: true)
                .accessibilityIdentifier("pixli.chat.input")
            Button(action: sendText) {
                Group {
                    if sending { ProgressView().tint(.white) }
                    else { Image(systemName: "arrow.up").font(.system(size: 18, weight: .semibold)) }
                }.frame(width: 45, height: 45)
            }
            .buttonStyle(.glassProminent).tint(PixliTheme.cyan)
            .accessibilityLabel("Send text Pixel").accessibilityIdentifier("pixli.chat.send")
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 10)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(bottomID, anchor: .bottom) }
    }
    private func dayTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
    private func sendText() {
        guard !sending else { return }
        let content = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        let bytes = Data(content.utf8)
        guard bytes.count <= 32 * 1024 else { error = "This message is too long. Keep text Pixels under 32 KB."; return }
        sending = true
        Task { @MainActor in
            defer { sending = false }
            do {
                if thread.isSelf {
                    _ = try store.saveForSelf(data: bytes, kind: .text, filename: "Pixel.txt", lifetime: .untilClosed)
                    draft = ""
                } else {
                    guard let friend = store.friends.first(where: { $0.id == thread.id && $0.verified }) else { throw PixliError.unknownFriend }
                    let payload = try store.compose(data: bytes, kind: .text, filename: "Pixel.txt", lifetime: .untilClosed, recipientID: friend.id)
                    draft = ""
                    await messenger.send(payload, to: friend.card)
                }
                PixliTheme.haptic()
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct ChatPixelBubble: View {
    @EnvironmentObject private var store: PixelStore
    @Environment(\.scenePhase) private var scenePhase
    let pixel: StoredPixel
    let isMine: Bool
    let onOpen: () -> Void
    @State private var savedText: String?
    @State private var savedImage: UIImage?

    private var openable: Bool { ChatThreads.canOpen(pixel) }
    private var gone: Bool { pixel.state == .opened || pixel.state == .delivered || pixel.state == .viewing }
    private var symbol: String {
        if gone { return pixel.outgoing ? "checkmark" : "sparkles" }
        switch pixel.kind { case .photo: return "photo"; case .video: return "play.rectangle"; case .text: return "text.bubble" }
    }
    private var detail: String {
        if pixel.outgoing { return ChatThreads.stateTitle(pixel) }
        if !openable { return ChatThreads.stateTitle(pixel) }
        if pixel.lifetime.isPermanent { return "Tap to open · Permanent" }
        if pixel.lifetime == .untilClosed { return "Tap to open · ∞" }
        return "Tap to open · \(pixel.lifetime.rawValue)s"
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if isMine { Spacer(minLength: 42) }
            VStack(alignment: isMine ? .trailing : .leading, spacing: 6) {
                Text(isMine ? "You" : pixel.senderName).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                Button(action: onOpen) {
                    VStack(alignment: .leading, spacing: 12) {
                        if let savedImage, scenePhase == .active {
                            Image(uiImage: savedImage).resizable().scaledToFill()
                                .frame(width: 215, height: 150).clipped().clipShape(RoundedRectangle(cornerRadius: 15))
                        }
                        if let savedText, scenePhase == .active {
                            Text(savedText).font(.body).lineLimit(8).multilineTextAlignment(.leading).foregroundStyle(.primary)
                        }
                        HStack(spacing: 12) {
                            Image(systemName: symbol).font(.system(size: 21, weight: .medium))
                                .foregroundStyle(gone ? Color.secondary : PixliTheme.cyan).frame(width: 27)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(ChatThreads.kindTitle(pixel) + " Pixel").font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                                Text(openable ? ChatThreads.stateTitle(pixel) : detail).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 5)
                            if openable {
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        if openable {
                            Text(detail).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(15).frame(maxWidth: 265, alignment: .leading)
                    .background(isMine ? PixliTheme.cyan.opacity(0.14) : Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 23))
                    .overlay(RoundedRectangle(cornerRadius: 23).strokeBorder(isMine ? PixliTheme.cyan.opacity(0.15) : .primary.opacity(0.04), lineWidth: 0.5))
                    .contentShape(RoundedRectangle(cornerRadius: 23))
                }
                .buttonStyle(.plain).disabled(!openable)
                .accessibilityIdentifier("pixli.pixel.\(pixel.id.uuidString)")
                .accessibilityLabel("\(isMine ? "You" : pixel.senderName), \(ChatThreads.kindTitle(pixel)) Pixel, \(ChatThreads.stateTitle(pixel)), \(detail)")
                Text(pixel.createdAt, style: .time).font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            if !isMine { Spacer(minLength: 42) }
        }
        .task(id: "\(pixel.id)-\(pixel.state.rawValue)") { loadPermanentPreview() }
        .onChange(of: scenePhase) { _, value in
            if value == .active { loadPermanentPreview() }
            else { savedText = nil; savedImage = nil }
        }
        .onDisappear { savedText = nil; savedImage = nil }
    }

    private func loadPermanentPreview() {
        savedText = nil; savedImage = nil
        guard pixel.lifetime.isPermanent, openable, scenePhase == .active,
              let payload = try? store.load(pixel.id) else { return }
        if payload.kind == .text { savedText = payload.text }
        if payload.kind == .photo { savedImage = PixelImage.preview(payload.data, maximumDimension: 500) }
    }
}
