import SwiftUI

struct StoriesView: View {
    @EnvironmentObject private var store: PixelStore
    let onOpen: (StoredPixel) -> Void
    let onCamera: () -> Void
    let onFriends: () -> Void
    private var stories: [StoredPixel] {
        store.pixels.filter { $0.isStory && !$0.outgoing && $0.state == .available && $0.expiresAt > Date() }
            .sorted { $0.createdAt > $1.createdAt }
    }
    var body: some View {
        VStack(spacing: 0) {
            PixliHeader(title: "Stories") {
                GlassIconButton(symbol: "plus", label: "Create a story", action: onCamera)
            }
            if stories.isEmpty {
                Spacer()
                PixliEmptyState(symbol: "circle.dashed.inset.filled", title: "A little of your day", detail: "Friends' stories appear here in time order. Yours disappear after 24 hours.")
                Button("Create a story", action: onCamera).buttonStyle(.glassProminent).padding(.top, 25)
                Spacer(); Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                        ForEach(stories) { story in
                            Button { onOpen(story) } label: { StoryCard(story: story) }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 22).padding(.bottom, 100)
                }.scrollIndicators(.hidden)
            }
        }.accessibilityIdentifier("pixli.stories.page")
        .task(id: stories.map(\.expiresAt).min()) {
            guard let expiry = stories.map(\.expiresAt).min() else { return }
            try? await Task.sleep(for: .seconds(max(0.05, expiry.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            do { try store.purgeExpired() } catch { store.lastError = error.localizedDescription }
        }
    }
}

private struct StoryCard: View {
    @EnvironmentObject private var store: PixelStore
    let story: StoredPixel
    @State private var image: UIImage?
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 26).fill(PixliTheme.gradient.opacity(0.2))
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: story.kind == .video ? "play.fill" : "sparkle").font(.largeTitle).foregroundStyle(PixliTheme.cyan).frame(maxWidth: .infinity, maxHeight: .infinity) }
            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 6) {
                Text(story.senderName).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                Text(story.createdAt, style: .relative).font(.caption2).foregroundStyle(.white.opacity(0.7))
            }.padding(16)
        }
        .frame(height: 230).clipShape(RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
        .task(id: story.id) {
            if story.kind == .photo, let payload = try? store.load(story.id) { image = PixelImage.preview(payload.data, maximumDimension: 700) }
        }
        .onDisappear { image = nil }
    }
}
