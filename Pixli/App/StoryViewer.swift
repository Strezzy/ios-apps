import SwiftUI

struct StoryViewer: View {
    @EnvironmentObject private var store: PixelStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isSceneCaptured) private var isCaptured

    let selection: StorySelection
    var onClose: (() -> Void)? = nil

    @State private var sequence: StorySequence?
    @State private var payload: PixelPayload?
    @State private var openedID: UUID?
    @State private var presentationID = UUID()
    @State private var startedAt: Date?
    @State private var deadline: Date?
    @State private var videoDuration: TimeInterval?
    @State private var advanceTask: Task<Void, Never>?
    @State private var expiryTask: Task<Void, Never>?
    @State private var loadingTask: Task<Void, Never>?
    @State private var error: String?
    @State private var closed = false
    @State private var deletionTarget: UUID?
    @State private var showingDelete = false
    @State private var pausedAt: Date?

    private var current: StoredPixel? { sequence?.current }
    private var availableIDs: Set<UUID> {
        Set(store.pixels.filter { StoryGrouping.isAvailable($0, now: Date()) }.map(\.id))
    }
    private var authorName: String {
        if selection.authorID == store.identity.id { return "Your story" }
        return store.friends.first(where: { $0.id == selection.authorID })?.card.displayName ?? current?.senderName ?? "Story"
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            media
            navigationAreas
            controls
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .simultaneousGesture(DragGesture(minimumDistance: 35).onEnded { value in
            if value.translation.height > 65 && abs(value.translation.height) > abs(value.translation.width) { close() }
        })
        .task {
            guard sequence == nil, !closed else { return }
            guard scenePhase == .active, !isCaptured else { close(); return }
            sequence = StorySequence(authorID: selection.authorID, pixels: store.pixels, now: Date())
            presentCurrent()
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { close() } }
        .onChange(of: isCaptured) { _, captured in if captured { close() } }
        .onChange(of: availableIDs) { _, ids in
            guard !closed, deletionTarget == nil, let current, !ids.contains(current.id) else { return }
            advance()
        }
        .alert("Delete this story post?", isPresented: $showingDelete, presenting: deletionTarget) { id in
            Button("Delete local copy", role: .destructive) { deleteStoryPost(id) }
            Button("Cancel", role: .cancel) { cancelDeletion(id) }
        } message: { _ in
            Text("This removes your copy. Copies already delivered to friends are unchanged.")
        }
        .onDisappear { finish() }
    }

    @ViewBuilder
    private var media: some View {
        if let payload, deletionTarget == nil, scenePhase == .active, !isCaptured, payload.expiresAt > Date() {
            let token = presentationID
            MediaSurface(data: payload.data, kind: payload.kind, filename: payload.filename,
                         playing: deletionTarget == nil,
                         looping: false,
                         onReady: { markReady(token: token) },
                         onPlaybackDuration: { duration in updateVideoDuration(duration, token: token) },
                         onPlaybackEnded: { if token == presentationID && !closed { advance() } },
                         onFailure: { message in fail(message, token: token) })
                .id(token)
                .privacySensitive()
                .accessibilityIdentifier("pixli.story.media")
        } else if isCaptured || scenePhase != .active {
            Text(isCaptured ? "Stop screen sharing or recording to view this story." : "Viewing paused")
                .font(.title2.weight(.semibold)).foregroundStyle(.white)
                .multilineTextAlignment(.center).padding(.horizontal, 32)
        } else if deletionTarget != nil {
            // Unmount playback while confirming so an in-flight media load
            // cannot start a new player after the pause request.
            Color.black
        } else if let error {
            ContentUnavailableView("Story unavailable", systemImage: "photo.badge.exclamationmark",
                                   description: Text(error)).foregroundStyle(.white)
        } else {
            ProgressView().tint(.white)
        }
    }

    private var navigationAreas: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                Button(action: previous) { Color.clear.contentShape(Rectangle()) }
                    .frame(width: proxy.size.width * 0.35)
                    .accessibilityLabel("Previous story post")
                    .accessibilityIdentifier("pixli.story.previous")
                Button(action: advance) { Color.clear.contentShape(Rectangle()) }
                    .accessibilityLabel("Next story post")
                    .accessibilityIdentifier("pixli.story.next")
            }.buttonStyle(.plain)
                .disabled(deletionTarget != nil)
        }
    }

    private var controls: some View {
        VStack(spacing: 13) {
            progressSegments
            HStack(spacing: 11) {
                PixliAvatar(name: authorName, size: 38, isSelf: selection.authorID == store.identity.id,
                            imageData: selection.authorID == store.identity.id ? store.identity.avatarJPEG : store.friends.first(where: { $0.id == selection.authorID })?.card.avatarJPEG)
                VStack(alignment: .leading, spacing: 3) {
                    Text(authorName).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    if let current {
                        Text(current.createdAt, style: .relative).font(.caption2).foregroundStyle(.white.opacity(0.7))
                    }
                }
                Spacer()
                if let sequence, !sequence.posts.isEmpty {
                    Text("\(min(sequence.index + 1, sequence.posts.count)) / \(sequence.posts.count)")
                        .font(.system(.caption, design: .rounded).weight(.medium))
                        .monospacedDigit().foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 11).padding(.vertical, 8).pixliGlass(in: Capsule())
                        .accessibilityIdentifier("pixli.story.position")
                }
                GlassIconButton(symbol: "trash", label: "Delete story post", tint: .white, size: 40, action: requestDeletion)
                    .disabled(current == nil || deletionTarget != nil)
                    .accessibilityIdentifier("pixli.story.delete")
                GlassIconButton(symbol: "xmark", label: "Close story", tint: .white, size: 40, action: close)
                    .accessibilityIdentifier("pixli.story.close")
            }
            .padding(.horizontal, 18)
            Spacer()
        }
        .padding(.top, 10)
        .background(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.62), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 135).ignoresSafeArea(edges: .top).allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var progressSegments: some View {
        if let sequence {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: startedAt == nil || deletionTarget != nil)) { context in
                HStack(spacing: 4) {
                    ForEach(Array(sequence.segmentRange()), id: \.self) { index in
                        GeometryReader { proxy in
                            Capsule().fill(.white.opacity(0.28))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(.white)
                                        .frame(width: proxy.size.width * CGFloat(segmentProgress(index, at: context.date)))
                                }
                        }.frame(height: 3)
                    }
                }
            }.frame(height: 3).padding(.horizontal, 18).accessibilityHidden(true)
        }
    }

    private func segmentProgress(_ index: Int, at date: Date) -> Double {
        guard let sequence else { return 0 }
        if index < sequence.index { return 1 }
        if index > sequence.index { return 0 }
        return StoryPlaybackRules.progress(at: pausedAt ?? date, startedAt: startedAt, deadline: deadline)
    }

    private func presentCurrent() {
        endCurrent()
        guard !closed, scenePhase == .active, !isCaptured, let record = current else { close(); return }
        let token = UUID()
        presentationID = token
        startedAt = nil
        deadline = nil
        videoDuration = nil
        error = nil
        do {
            let loaded = try store.beginViewing(record.id)
            openedID = loaded.id
            guard loaded.isStory, loaded.expiresAt > Date() else { throw PixliError.expired }
            payload = loaded
            // This timer is absolute and runs even if media never becomes ready.
            expiryTask = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(max(0, loaded.expiresAt.timeIntervalSinceNow))) }
                catch { return }
                guard token == presentationID, !closed, !Task.isCancelled else { return }
                payload = nil
                do { try store.purgeExpired() } catch { store.lastError = error.localizedDescription }
                // A confirmation pauses navigation, never the absolute privacy deadline.
                if deletionTarget == nil { advance() }
            }
            loadingTask = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(StoryPlaybackRules.loadingTimeout)) }
                catch { return }
                guard token == presentationID, !closed, startedAt == nil, !Task.isCancelled else { return }
                fail("This post couldn't be opened.", token: token)
            }
        } catch {
            fail(error.localizedDescription, token: token)
        }
    }

    private func markReady(token: UUID) {
        guard token == presentationID, !closed, deletionTarget == nil, startedAt == nil, payload != nil else { return }
        loadingTask?.cancel(); loadingTask = nil
        startedAt = Date()
        scheduleAdvance(token: token)
    }

    private func updateVideoDuration(_ duration: TimeInterval, token: UUID) {
        guard token == presentationID, !closed, deletionTarget == nil, duration.isFinite, duration > 0 else { return }
        videoDuration = duration
        if startedAt != nil { scheduleAdvance(token: token) }
    }

    private func scheduleAdvance(token: UUID) {
        guard token == presentationID, !closed, deletionTarget == nil, let payload, let startedAt else { return }
        let duration = StoryPlaybackRules.duration(kind: payload.kind, lifetime: payload.lifetime, videoDuration: videoDuration)
        let end = StoryPlaybackRules.deadline(startedAt: startedAt, duration: duration, expiresAt: payload.expiresAt)
        deadline = end
        advanceTask?.cancel()
        advanceTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow))) }
            catch { return }
            guard token == presentationID, !closed, !Task.isCancelled else { return }
            advance()
        }
    }

    private func fail(_ message: String, token: UUID) {
        guard token == presentationID, !closed, deletionTarget == nil else { return }
        loadingTask?.cancel(); loadingTask = nil
        finishOpenedPost()
        payload = nil
        error = message
        startedAt = Date()
        deadline = Date().addingTimeInterval(StoryPlaybackRules.failedPostDuration)
        advanceTask?.cancel()
        advanceTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(StoryPlaybackRules.failedPostDuration)) }
            catch { return }
            guard token == presentationID, !closed, !Task.isCancelled else { return }
            advance()
        }
    }

    private func advance() {
        guard !closed, deletionTarget == nil, var updated = sequence else { return }
        endCurrent()
        if updated.advance(now: Date(), availableIDs: availableIDs) {
            sequence = updated
            presentCurrent()
        } else {
            sequence = updated
            close()
        }
    }

    private func previous() {
        guard !closed, deletionTarget == nil, var updated = sequence else { return }
        endCurrent()
        if updated.previous(now: Date(), availableIDs: availableIDs) {
            sequence = updated
            presentCurrent()
        } else { close() }
    }

    private func requestDeletion() {
        guard !closed, deletionTarget == nil, let current else { return }
        // Keep the exact post selected when the action opened. All navigation and
        // media callbacks stay paused until this request is resolved.
        deletionTarget = current.id
        pausedAt = Date()
        advanceTask?.cancel(); advanceTask = nil
        loadingTask?.cancel(); loadingTask = nil
        showingDelete = true
    }

    private func cancelDeletion(_ id: UUID) {
        guard !closed, deletionTarget == id else { return }
        showingDelete = false
        deletionTarget = nil
        pausedAt = nil
        if current?.id == id && !availableIDs.contains(id) {
            advance()
        } else {
            // Recreate the media and callback generation, restarting this post.
            presentCurrent()
        }
    }

    private func deleteStoryPost(_ id: UUID) {
        guard !closed, deletionTarget == id else { return }
        endCurrent()
        showingDelete = false
        deletionTarget = nil
        pausedAt = nil
        do { try store.delete(id) } catch { store.lastError = error.localizedDescription }
        if current?.id == id && !availableIDs.contains(id) {
            advance()
        } else {
            // A failed deletion keeps the existing post; it cannot target its successor.
            presentCurrent()
        }
    }

    private func endCurrent() {
        advanceTask?.cancel(); advanceTask = nil
        expiryTask?.cancel(); expiryTask = nil
        loadingTask?.cancel(); loadingTask = nil
        finishOpenedPost()
        payload = nil
        presentationID = UUID()
    }

    private func finishOpenedPost() {
        guard let openedID else { return }
        do { try store.finishViewing(openedID) } catch { store.lastError = error.localizedDescription }
        self.openedID = nil
    }

    private func close() {
        guard !closed else { return }
        finish()
        if let onClose { onClose() } else { dismiss() }
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        showingDelete = false
        deletionTarget = nil
        pausedAt = nil
        endCurrent()
        do { try store.purgeExpired() } catch { store.lastError = error.localizedDescription }
    }
}
