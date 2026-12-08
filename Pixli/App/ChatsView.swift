import SwiftUI

struct ChatsView: View {
    @EnvironmentObject private var store: PixelStore
    @EnvironmentObject private var messenger: Messenger
    let onOpen: (StoredPixel) -> Void
    let onFriends: () -> Void
    @State private var query = ""
    @State private var activeFriend: Friend?
    private var pixels: [StoredPixel] {
        store.pixels.filter { !$0.isStory && (query.isEmpty || $0.senderName.localizedCaseInsensitiveContains(query)) }
            .sorted { $0.createdAt > $1.createdAt }
    }
    var body: some View {
        VStack(spacing: 0) {
            PixliHeader(title: "Chats") {
                GlassIconButton(symbol: "square.and.pencil", label: "New chat", action: onFriends)
            }
            if !pixels.isEmpty || !store.friends.isEmpty {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Find a friend", text: $query).font(.subheadline).autocorrectionDisabled()
                }.padding(.horizontal, 16).padding(.vertical, 12).pixliGlass(in: Capsule())
                    .padding(.horizontal, 22).padding(.bottom, 14)
            }
            if pixels.isEmpty && store.friends.isEmpty {
                Spacer()
                PixliEmptyState(symbol: "bubble.left.and.bubble.right", title: "Your people, right here", detail: "Add a friend or send a Pixel to Just me to try it out.")
                Button("Add a friend", action: onFriends).buttonStyle(.glassProminent).padding(.top, 25)
                Spacer(); Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if !store.friends.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 21) {
                                    ForEach(store.friends.filter { query.isEmpty || $0.card.displayName.localizedCaseInsensitiveContains(query) }) { friend in
                                        Button { activeFriend = friend } label: {
                                            VStack(spacing: 7) {
                                                PixliAvatar(name: friend.card.displayName)
                                                    .overlay(alignment: .bottomTrailing) {
                                                        if messenger.connectedIDs.contains(friend.id) {
                                                            Circle().fill(.green).frame(width: 10, height: 10).overlay(Circle().stroke(.background, lineWidth: 2))
                                                        }
                                                    }
                                                Text(friend.card.displayName).font(.caption).lineLimit(1).frame(width: 65)
                                            }
                                        }.buttonStyle(.plain)
                                    }
                                }.padding(.horizontal, 24).padding(.vertical, 12)
                            }
                        }
                        ForEach(pixels) { pixel in
                            Button { if canOpen(pixel) { onOpen(pixel) } } label: { PixelRow(pixel: pixel) }
                                .buttonStyle(.plain).disabled(!canOpen(pixel))
                                .accessibilityIdentifier("pixli.pixel.\(pixel.id.uuidString)")
                            Divider().padding(.leading, 91).opacity(0.4)
                        }
                    }.padding(.bottom, 100)
                }.scrollIndicators(.hidden)
                    .refreshable { await messenger.refreshMailbox(); await messenger.retryQueued() }
            }
        }.accessibilityIdentifier("pixli.chats.page")
            .sheet(item: $activeFriend) { friend in ConversationView(friend: friend, onOpen: onOpen) }
    }
    private func canOpen(_ pixel: StoredPixel) -> Bool { !pixel.outgoing && pixel.state == .available }
}

struct PixelRow: View {
    @EnvironmentObject private var store: PixelStore
    let pixel: StoredPixel
    private var opened: Bool { pixel.state == .opened }
    private var stateText: String {
        switch pixel.state {
        case .available: return pixel.lifetime.isPermanent ? "Saved Pixel" : "New Pixel · tap to view"
        case .viewing: return "Opened"
        case .opened: return "Opened · gone"
        case .queued: return "Waiting to deliver"
        case .delivered: return "Delivered"
        }
    }
    var body: some View {
        HStack(spacing: 15) {
            PixliAvatar(name: pixel.senderName, size: 51)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(pixel.outgoing ? "To \(store.friends.first(where: { $0.id == pixel.recipientID })?.card.displayName ?? "friend")" : pixel.senderName)
                        .font(.system(size: 16, weight: opened ? .medium : .semibold))
                    Spacer()
                    Text(pixel.createdAt, style: .time).font(.caption2).foregroundStyle(.tertiary)
                }
                HStack(spacing: 7) {
                    Image(systemName: opened ? "square" : (pixel.kind == .video ? "play.rectangle.fill" : (pixel.kind == .text ? "bubble.left.fill" : "square.fill")))
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(opened ? .secondary : PixliTheme.cyan)
                    Text(stateText).font(.caption).foregroundStyle(opened ? .secondary : PixliTheme.cyan)
                    if pixel.lifetime == .untilClosed { Text("∞").font(.caption).foregroundStyle(.secondary) }
                }
            }
        }.padding(.horizontal, 24).padding(.vertical, 17).contentShape(Rectangle())
    }
}

struct ConversationView: View {
    @EnvironmentObject private var store: PixelStore
    @EnvironmentObject private var messenger: Messenger
    @Environment(\.dismiss) private var dismiss
    let friend: Friend
    let onOpen: (StoredPixel) -> Void
    @State private var text = ""
    @State private var sending = false
    @State private var error: String?
    private var pixels: [StoredPixel] {
        store.pixels.filter { !$0.isStory && ($0.senderID == friend.id || $0.recipientID == friend.id) }.sorted { $0.createdAt < $1.createdAt }
    }
    var body: some View {
        NavigationStack {
            ZStack {
                PixliBackground()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(pixels) { pixel in
                            Button {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onOpen(pixel) }
                            } label: { PixelRow(pixel: pixel) }.buttonStyle(.plain)
                                .disabled(pixel.outgoing || pixel.state != .available)
                        }
                    }
                }
            }
            .navigationTitle(friend.card.displayName).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    TextField("Send a Pixel", text: $text, axis: .vertical).lineLimit(1...4)
                        .padding(.horizontal, 18).padding(.vertical, 14).pixliGlass(in: RoundedRectangle(cornerRadius: 24))
                    GlassIconButton(symbol: "arrow.up", label: "Send text Pixel", tint: PixliTheme.cyan) { sendText() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
                }.padding(16)
            }
            .alert("Couldn't send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
    }
    private func sendText() {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }; sending = true
        Task { @MainActor in
            defer { sending = false }
            do {
                let payload = try store.compose(data: Data(content.utf8), kind: .text, filename: "Pixel.txt", lifetime: .untilClosed, isStory: false, recipientID: friend.id)
                text = ""; await messenger.send(payload, to: friend.card)
            } catch { self.error = error.localizedDescription }
        }
    }
}
