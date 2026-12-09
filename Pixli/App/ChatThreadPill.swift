import SwiftUI
import UIKit

/// Two sibling controls keep opening a photo separate from opening a conversation.
struct ChatThreadPill: View {
    @EnvironmentObject private var store: PixelStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isSceneCaptured) private var isCaptured
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    let thread: ChatThreadSummary
    let connected: Bool
    let previewsEnabled: Bool
    let onChat: () -> Void
    let onPhoto: (StoredPixel) -> Void
    let onPin: () -> Void
    @State private var thumbnail: Data?
    @State private var thumbnailID: UUID?
    @State private var snippet: String?
    @State private var snippetID: UUID?
    @State private var visible = false

    private var canDisplay: Bool { previewsEnabled && visible && scenePhase == .active && !isCaptured }
    private var avatar: Data? { thread.isSelf ? store.identity.avatarJPEG : thread.friend?.card.avatarJPEG }
    private var canOpenPhoto: Bool {
        canDisplay && thread.newestPhoto.map { $0.openedAt == nil && ChatThreads.canOpen($0) } == true
    }
    private var visibleSnippet: String? {
        canDisplay && snippetID == thread.latestReceivedText?.id ? snippet : nil
    }
    private var visibleThumbnail: Data? {
        canDisplay && thumbnailID == thread.newestPhoto?.id ? thumbnail : nil
    }
    private var previewKey: String {
        "\(thread.newestPhoto?.id.uuidString ?? "none")-\(thread.latestReceivedText?.id.uuidString ?? "none")-\(canDisplay)"
    }
    private var ringColor: Color? {
        switch thread.newestUnreadKind {
        case .photo, .video: return PixliTheme.blue
        case .text: return .yellow
        case nil: return nil
        }
    }
    private var status: String {
        if thread.hasUnreadMedia && thread.hasUnreadText { return thread.newestPhoto != nil ? "Photo + text" : "Video + text" }
        if let kind = thread.newestUnreadKind { return kind == .text ? "New chat" : (kind == .video ? "New video" : "New photo") }
        if thread.isSelf { return "Just for you" }
        if connected { return "Nearby" }
        if thread.latest != nil { return "Open chat" }
        return "Say hello"
    }
    private var accessibilitySummary: String {
        var parts = [String]()
        if thread.isPinned { parts.append("Pinned") }
        parts.append("\(thread.unreadMediaCount) unread \(thread.unreadMediaCount == 1 ? "photo or video" : "photos or videos")")
        parts.append("\(thread.unreadTextCount) unread \(thread.unreadTextCount == 1 ? "text" : "texts")")
        if let visibleSnippet { parts.append(visibleSnippet) }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 9) {
            Button {
                if let photo = thread.newestPhoto, canDisplay,
                   let current = store.pixels.first(where: { $0.id == photo.id }),
                   current.openedAt == nil, ChatThreads.canOpen(current) {
                    PixliTheme.haptic(); onPhoto(current)
                } else { onChat() }
            } label: {
                ZStack {
                    if let visibleThumbnail, let image = UIImage(data: visibleThumbnail) {
                        Image(uiImage: image).interpolation(.none).resizable().scaledToFill()
                            .frame(width: 44, height: 44).clipShape(Circle())
                    } else {
                        PixliAvatar(name: thread.title, size: 44, isSelf: thread.isSelf, imageData: avatar)
                    }
                    if let ringColor {
                        UnreadRing(color: ringColor, animate: canDisplay && !reduceMotion)
                            .frame(width: 51, height: 51)
                    } else {
                        Circle().strokeBorder(.primary.opacity(0.07), lineWidth: 0.7)
                            .frame(width: 48, height: 48)
                    }
                }.frame(width: 52, height: 58).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(canOpenPhoto ? "Open photo from \(thread.title)" : "Open chat with \(thread.title)")
            .accessibilityHint(canOpenPhoto ? "Opens this photo directly" : "Opens the conversation")
            .accessibilityValue(thread.newestUnreadKind == .text ? "Yellow ring, new text" : (thread.hasUnreadMedia ? "Blue ring, new photo or video" : ""))
            .accessibilityIdentifier("pixli.thread.avatar.\(thread.id)")

            Button(action: onChat) {
                HStack(spacing: 5) {
                    VStack(alignment: .leading, spacing: 6) {
                        AlternatingChatLabel(title: thread.title, preview: visibleSnippet,
                                             animate: canDisplay && !reduceMotion && !typeSize.isAccessibilitySize)
                        HStack(spacing: 4) {
                            if thread.isPinned {
                                Image(systemName: "pin.fill").font(.system(size: 8, weight: .semibold))
                            }
                            if thread.hasUnreadMedia { Circle().fill(PixliTheme.blue).frame(width: 4, height: 4) }
                            if thread.hasUnreadText { Circle().fill(.yellow).frame(width: 4, height: 4) }
                            Text(status).font(.caption2.weight(.medium)).lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }.foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(thread.title)
            .accessibilityValue(accessibilitySummary)
            .accessibilityHint(thread.isSelf ? "Opens your conversation" : "Opens the conversation. Touch and hold to pin.")
            .accessibilityIdentifier("pixli.thread.\(thread.id)")
        }
        .padding(.leading, 10).padding(.trailing, 13).padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 80)
        .pixliGlass(in: Capsule(), interactive: true)
        .contentShape(.contextMenuPreview, Capsule())
        .contextMenu {
            if !thread.isSelf {
                Button(action: onPin) { Label(thread.isPinned ? "Unpin chat" : "Pin chat", systemImage: thread.isPinned ? "pin.slash" : "pin") }
            }
        }
        .accessibilityElement(children: .contain)
        .privacySensitive()
        .task(id: previewKey) { await loadPreviews() }
        .onAppear { visible = true }
        .onDisappear { visible = false; clearPreviews() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { clearPreviews() } }
        .onChange(of: isCaptured) { _, captured in if captured { clearPreviews() } }
        .onChange(of: previewsEnabled) { _, enabled in if !enabled { clearPreviews() } }
    }

    private func clearPreviews() { thumbnail = nil; thumbnailID = nil; snippet = nil; snippetID = nil }

    @MainActor private func loadPreviews() async {
        clearPreviews()
        guard canDisplay else { return }
        if let text = thread.latestReceivedText, let payload = try? store.previewPayload(text.id) {
            snippet = InboxPreview.text(payload.text)
            snippetID = text.id
        }
        guard let photo = thread.newestPhoto, let payload = try? store.previewPayload(photo.id) else { return }
        let bytes = payload.data
        let result = await Task.detached(priority: .utility) { InboxPreview.pixelatedPhoto(bytes) }.value
        // Eligibility is checked again after decoding; opening/expiry can race that work.
        guard !Task.isCancelled, canDisplay,
              let current = store.pixels.first(where: { $0.id == photo.id }),
              current.openedAt == nil, ChatThreads.canOpen(current) else { return }
        thumbnail = result
        thumbnailID = photo.id
    }
}

private struct UnreadRing: View {
    let color: Color
    let animate: Bool
    @State private var expanded = false
    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(expanded ? 0.12 : 0.28), lineWidth: expanded ? 5 : 3)
                .scaleEffect(expanded ? 1.09 : 1).blur(radius: 2.5)
            Circle().stroke(color.opacity(expanded ? 0.98 : 0.72), lineWidth: 2.3)
        }
        .animation(animate ? .easeInOut(duration: 1.35).repeatForever(autoreverses: true) : nil, value: expanded)
        .onAppear { expanded = animate }
        .onChange(of: animate) { _, value in expanded = value }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}

private struct AlternatingChatLabel: View {
    let title: String
    let preview: String?
    let animate: Bool
    @ScaledMetric(relativeTo: .subheadline) private var titleSize: CGFloat = 14
    @ScaledMetric(relativeTo: .caption) private var previewSize: CGFloat = 12
    @State private var rendered = ""
    @State private var renderedSource: String?
    @State private var showsPreview = false
    @State private var opacity = 1.0
    private var canRenderPreview: Bool { animate && showsPreview && preview != nil && preview == renderedSource }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(canRenderPreview ? rendered : title)
                .font(.system(size: canRenderPreview ? previewSize : titleSize, weight: canRenderPreview ? .medium : .semibold))
                .foregroundStyle(canRenderPreview ? .secondary : .primary)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).opacity(opacity)
            if !animate, let preview {
                Text(preview).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(minHeight: 19, alignment: .leading)
        .accessibilityHidden(true)
        .task(id: "\(title)-\(preview ?? "")-\(animate)") {
            showsPreview = false; rendered = ""; renderedSource = nil; opacity = 1
            guard animate, let preview, !preview.isEmpty else { return }
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(2.8))
                    withAnimation(.easeOut(duration: 0.18)) { opacity = 0 }
                    try await Task.sleep(for: .seconds(0.2))
                    showsPreview = true; rendered = ""; renderedSource = preview; opacity = 1
                    for character in preview.prefix(45) {
                        try Task.checkCancellation()
                        rendered.append(character)
                        try await Task.sleep(for: .milliseconds(38))
                    }
                    try await Task.sleep(for: .seconds(2.3))
                    withAnimation(.easeOut(duration: 0.18)) { opacity = 0 }
                    try await Task.sleep(for: .seconds(0.2))
                    showsPreview = false
                    withAnimation(.easeIn(duration: 0.2)) { opacity = 1 }
                }
            } catch { /* View changes cancel the loop; the new task resets its state. */ }
        }
    }
}
