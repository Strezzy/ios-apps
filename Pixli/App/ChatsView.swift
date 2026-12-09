import SwiftUI

struct ChatsView: View {
    @EnvironmentObject private var store: PixelStore
    @EnvironmentObject private var messenger: Messenger
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    let onOpen: (StoredPixel) -> Void
    let onFriends: () -> Void
    var onCamera: (String?) -> Void = { _ in }
    var onConversationChanged: (Bool) -> Void = { _ in }
    var previewsEnabled = true
    @State private var query = ""
    @State private var activeThreadID: String?
    @State private var drafts: [String: String] = [:]
    @State private var now = Date()
    @State private var pinError: String?
    @FocusState private var searchFocused: Bool

    private var threads: [ChatThreadSummary] {
        ChatThreads.summaries(identity: store.identity, friends: store.friends, pixels: store.pixels, query: query, now: now)
    }
    private var nextExpiry: Date? {
        store.pixels.filter { !$0.outgoing && !$0.isStory && $0.state == .available && !$0.lifetime.isPermanent && $0.expiresAt > now }
            .map(\.expiresAt).min()
    }
    private var activeThread: ChatThreadSummary? {
        guard let activeThreadID else { return nil }
        return ChatThreads.summaries(identity: store.identity, friends: store.friends, pixels: store.pixels)
            .first { $0.id == activeThreadID }
    }

    var body: some View {
        ZStack {
            if let thread = activeThread {
                ChatConversationView(thread: thread, draft: draft(for: thread.id),
                    onBack: closeConversation, onOpen: onOpen,
                    onCamera: { onCamera(thread.id) })
                    .id(thread.id)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                inbox.transition(.opacity)
            }
        }
        .onAppear { now = Date(); onConversationChanged(activeThread != nil) }
        .onDisappear { onConversationChanged(false) }
        .onChange(of: activeThreadID) { _, _ in onConversationChanged(activeThread != nil) }
        .onChange(of: store.friends.map(\.id)) { _, ids in
            drafts = drafts.filter { $0.key == ChatThreadSummary.selfID || ids.contains($0.key) }
            if let id = activeThreadID, id != ChatThreadSummary.selfID, !ids.contains(id) { closeConversation() }
        }
        .task(id: nextExpiry) {
            guard let expiry = nextExpiry else { return }
            do { try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow))) }
            catch { return }
            guard !Task.isCancelled else { return }
            now = Date()
            do { try store.purgeExpired() } catch { store.lastError = error.localizedDescription }
        }
        .alert("Couldn't update pin", isPresented: Binding(get: { pinError != nil }, set: { if !$0 { pinError = nil } })) {
            Button("OK") { pinError = nil }
        } message: { Text(pinError ?? "") }
    }

    private var inbox: some View {
        VStack(spacing: 0) {
            PixliHeader(title: "Chats") {
                GlassIconButton(symbol: "square.and.pencil", label: "New chat", action: onFriends)
            }
            if !store.friends.isEmpty {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Find a chat", text: $query).font(.subheadline).autocorrectionDisabled()
                        .focused($searchFocused).submitLabel(.search)
                }.padding(.horizontal, 16).padding(.vertical, 12).pixliGlass(in: Capsule())
                    .padding(.horizontal, 22).padding(.bottom, 14)
            }
            GeometryReader { geometry in
                ScrollView {
                    LazyVGrid(columns: columns(for: geometry.size.width), alignment: .center, spacing: 15) {
                        ForEach(threads) { thread in
                            ChatThreadPill(thread: thread, connected: messenger.connectedIDs.contains(thread.id), previewsEnabled: previewsEnabled,
                                           onChat: { openConversation(thread.id) }, onPhoto: onOpen,
                                           onPin: { setPinned(!thread.isPinned, thread: thread) })
                        }
                    }
                    .padding(.horizontal, 18).padding(.top, 9)
                    .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86), value: threads.map(\.id))
                    if store.friends.isEmpty {
                        Button(action: onFriends) {
                            Label("Add a friend", systemImage: "person.badge.plus")
                                .font(.subheadline.weight(.medium)).padding(.horizontal, 18).padding(.vertical, 10)
                        }.buttonStyle(.glass).padding(.top, 26)
                    } else if threads.count == 1 && !query.isEmpty {
                        Text("No matching friends").font(.subheadline).foregroundStyle(.secondary).padding(.top, 26)
                    }
                }
                .safeAreaPadding(.bottom, 22)
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await messenger.refreshMailbox(); await messenger.retryQueued(); now = Date() }
            }
        }
    }

    private func columns(for width: CGFloat) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize || width < 355 ? 1 : 2)
    }
    private func setPinned(_ pinned: Bool, thread: ChatThreadSummary) {
        guard !thread.isSelf else { return }
        do { try store.setPinned(pinned, friendID: thread.id); PixliTheme.haptic() }
        catch { pinError = error.localizedDescription }
    }

    private func draft(for id: String) -> Binding<String> {
        Binding(get: { drafts[id] ?? "" }, set: { drafts[id] = $0 })
    }
    private func openConversation(_ id: String) {
        searchFocused = false
        PixliTheme.haptic()
        withAnimation(reduceMotion ? .linear(duration: 0.1) : .spring(response: 0.36, dampingFraction: 0.9)) { activeThreadID = id }
    }
    private func closeConversation() {
        withAnimation(reduceMotion ? .linear(duration: 0.1) : .spring(response: 0.36, dampingFraction: 0.9)) { activeThreadID = nil }
    }
}
