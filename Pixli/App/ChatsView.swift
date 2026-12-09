import SwiftUI

struct ChatsView: View {
    @EnvironmentObject private var store: PixelStore
    @EnvironmentObject private var messenger: Messenger
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onOpen: (StoredPixel) -> Void
    let onFriends: () -> Void
    var onCamera: (String?) -> Void = { _ in }
    var onConversationChanged: (Bool) -> Void = { _ in }
    @State private var query = ""
    @State private var activeThreadID: String?
    @State private var drafts: [String: String] = [:]
    @FocusState private var searchFocused: Bool

    private var threads: [ChatThreadSummary] {
        ChatThreads.summaries(identity: store.identity, friends: store.friends, pixels: store.pixels, query: query)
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
        .accessibilityIdentifier("pixli.chats.page")
        .onAppear { onConversationChanged(activeThread != nil) }
        .onDisappear { onConversationChanged(false) }
        .onChange(of: activeThreadID) { _, _ in onConversationChanged(activeThread != nil) }
        .onChange(of: store.friends.map(\.id)) { _, ids in
            drafts = drafts.filter { $0.key == ChatThreadSummary.selfID || ids.contains($0.key) }
            if let id = activeThreadID, id != ChatThreadSummary.selfID, !ids.contains(id) { closeConversation() }
        }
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
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(threads) { thread in
                        Button { openConversation(thread.id) } label: {
                            ChatThreadRow(thread: thread, connected: messenger.connectedIDs.contains(thread.id))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("pixli.thread.\(thread.id)")
                        Divider().padding(.leading, 91).padding(.trailing, 24).opacity(0.35)
                    }
                    if store.friends.isEmpty {
                        Button(action: onFriends) {
                            Label("Add a friend", systemImage: "person.badge.plus")
                                .font(.subheadline.weight(.medium)).padding(.horizontal, 18).padding(.vertical, 10)
                        }.buttonStyle(.glass).padding(.top, 26)
                    } else if threads.count == 1 && !query.isEmpty {
                        Text("No matching friends").font(.subheadline).foregroundStyle(.secondary).padding(.top, 26)
                    }
                }.padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await messenger.refreshMailbox(); await messenger.retryQueued() }
        }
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

private struct ChatThreadRow: View {
    let thread: ChatThreadSummary
    let connected: Bool
    var body: some View {
        HStack(spacing: 15) {
            PixliAvatar(name: thread.title, size: 52, isSelf: thread.isSelf)
                .overlay(alignment: .bottomTrailing) {
                    if connected && !thread.isSelf {
                        Circle().fill(.green).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 2))
                    }
                }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(thread.title).font(.system(size: 16, weight: .semibold))
                    if thread.isSelf { Text("You").font(.caption).foregroundStyle(.secondary) }
                    Spacer(minLength: 8)
                    if let latest = thread.latest {
                        Text(latest.createdAt, style: .time).font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                HStack(spacing: 5) {
                    Text(thread.latest.map { ChatThreads.preview($0, isSelf: thread.isSelf) } ?? (thread.isSelf ? "Photos, videos and messages to yourself" : "Send a Pixel"))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 18).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
