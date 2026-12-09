import SwiftUI
import AVFoundation

struct StoriesView: View {
    @EnvironmentObject private var store: PixelStore
    let onOpen: (StorySelection) -> Void
    let onCamera: () -> Void
    let onFriends: () -> Void

    private var groups: [StoryGroup] { StoryGrouping.groups(from: store.pixels, now: Date()) }
    private var nextExpiry: Date? {
        store.pixels.filter { $0.isStory && !$0.outgoing && $0.state == .available }.map(\.expiresAt).min()
    }

    var body: some View {
        VStack(spacing: 0) {
            PixliHeader(title: "Stories") {
                GlassIconButton(symbol: "plus", label: "Create a story", action: onCamera)
            }
            if groups.isEmpty {
                Spacer()
                PixliEmptyState(symbol: "circle.dashed.inset.filled", title: "No stories yet",
                                detail: "Friends' posts appear together and expire after 24 hours.")
                Button("Create a story", action: onCamera).buttonStyle(.glassProminent).padding(.top, 25)
                Button("Add a friend", action: onFriends).font(.subheadline).padding(.top, 10)
                Spacer(); Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 138, maximum: 180), spacing: 24)], alignment: .center, spacing: 30) {
                        ForEach(groups) { group in
                            Button { onOpen(StorySelection(authorID: group.authorID)) } label: {
                                StoryBubble(group: group,
                                            name: group.authorID == store.identity.id ? "Your story" : currentName(for: group))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel("\(group.authorID == store.identity.id ? "Your story" : currentName(for: group)), \(group.posts.count) \(group.posts.count == 1 ? "post" : "posts")")
                            .accessibilityHint("Plays this person's story from the beginning")
                            .accessibilityIdentifier("pixli.story.author.\(group.authorID)")
                        }
                    }
                    .padding(.horizontal, 26).padding(.top, 10).padding(.bottom, 28)
                }.scrollIndicators(.hidden)
            }
        }
        .task(id: nextExpiry) {
            guard let expiry = nextExpiry else { return }
            do { try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow))) }
            catch { return }
            guard !Task.isCancelled else { return }
            do { try store.purgeExpired() } catch { store.lastError = error.localizedDescription }
        }
    }

    private func currentName(for group: StoryGroup) -> String {
        store.friends.first(where: { $0.id == group.authorID })?.card.displayName ?? group.displayName
    }
}

private struct StoryBubble: View {
    @EnvironmentObject private var store: PixelStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isSceneCaptured) private var isCaptured
    let group: StoryGroup
    let name: String
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 13) {
            ZStack {
                Circle().fill(PixliTheme.gradient.opacity(0.08))
                if let image, scenePhase == .active, !isCaptured {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 108, height: 108).clipShape(Circle())
                } else {
                    PixliAvatar(name: name, size: 108, isSelf: group.authorID == store.identity.id,
                                imageData: group.authorID == store.identity.id ? store.identity.avatarJPEG : store.friends.first(where: { $0.id == group.authorID })?.card.avatarJPEG)
                }
                StoryRing(count: group.posts.count).padding(3)
            }
            .frame(width: 124, height: 124)
            .padding(6)
            .pixliGlass(in: Circle(), interactive: true)
            .overlay(alignment: .bottomTrailing) {
                if group.posts.count > 1 {
                    Text("\(group.posts.count)").font(.system(.caption2, design: .rounded).weight(.semibold))
                        .foregroundStyle(.primary).frame(minWidth: 27, minHeight: 27)
                        .pixliGlass(in: Circle()).offset(x: -4, y: -3)
                }
            }
            VStack(spacing: 4) {
                Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                Text(group.latestAt, style: .relative).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .privacySensitive()
        .task(id: "\(group.cover.id.uuidString)-\(scenePhase == .active)-\(isCaptured)") {
            image = nil
            guard scenePhase == .active, !isCaptured,
                  let payload = try? store.load(group.cover.id) else { return }
            if payload.kind == .photo {
                image = PixelImage.preview(payload.data, maximumDimension: 360)
            } else if payload.kind == .video {
                let memory = MemoryVideoAsset(data: payload.data, filename: payload.filename)
                let generator = AVAssetImageGenerator(asset: memory.asset)
                generator.maximumSize = CGSize(width: 360, height: 360)
                generator.appliesPreferredTrackTransform = true
                defer { withExtendedLifetime(memory) { }; generator.cancelAllCGImageGeneration() }
                if let frame = try? await generator.image(at: .zero), !Task.isCancelled,
                   group.cover.expiresAt > Date() {
                    image = UIImage(cgImage: frame.image)
                }
            }
        }
        .onDisappear { image = nil }
    }
}

private struct StoryRing: View {
    let count: Int
    private var segments: Int { min(24, max(1, count)) }
    var body: some View {
        ZStack {
            ForEach(0..<segments, id: \.self) { index in
                Circle()
                    .trim(from: CGFloat(index) / CGFloat(segments) + (segments > 1 ? 0.006 : 0),
                          to: CGFloat(index + 1) / CGFloat(segments) - (segments > 1 ? 0.006 : 0))
                    .stroke(PixliTheme.gradient, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }.accessibilityHidden(true)
    }
}
