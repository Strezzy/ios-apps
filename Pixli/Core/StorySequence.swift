import Foundation

struct StorySelection: Identifiable, Equatable {
    // A fresh identity prevents an outgoing opacity transition from reusing the
    // closed viewer state when the same author is opened again immediately.
    let id = UUID()
    let authorID: String
}

struct StoryGroup: Identifiable {
    let authorID: String
    let displayName: String
    /// Each author's posts are always oldest first, regardless of inbox order.
    let posts: [StoredPixel]
    let cover: StoredPixel
    var id: String { authorID }
    var latestAt: Date { cover.createdAt }
}

enum StoryGrouping {
    static func isAvailable(_ pixel: StoredPixel, now: Date) -> Bool {
        pixel.isStory && !pixel.outgoing && pixel.state == .available && pixel.expiresAt > now
    }

    static func posts(for authorID: String, in pixels: [StoredPixel], now: Date) -> [StoredPixel] {
        pixels.filter { $0.senderID == authorID && isAvailable($0, now: now) }.sorted(by: chronological)
    }

    static func groups(from pixels: [StoredPixel], now: Date) -> [StoryGroup] {
        let grouped = Dictionary(grouping: pixels.filter { isAvailable($0, now: now) }, by: \.senderID)
        return grouped.compactMap { authorID, pixels in
            let ordered = pixels.sorted(by: chronological)
            guard let latest = ordered.last else { return nil }
            return StoryGroup(authorID: authorID, displayName: latest.senderName, posts: ordered, cover: latest)
        }.sorted {
            if $0.latestAt != $1.latestAt { return $0.latestAt > $1.latestAt }
            return $0.authorID < $1.authorID
        }
    }

    private static func chronological(_ lhs: StoredPixel, _ rhs: StoredPixel) -> Bool {
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

/// A viewing session snapshots the selected author's posts. New posts appear the
/// next time the bubble is opened; they cannot jump into an active sequence.
struct StorySequence {
    let authorID: String
    let posts: [StoredPixel]
    private(set) var index: Int = 0
    private(set) var isFinished: Bool

    init(authorID: String, pixels: [StoredPixel], now: Date) {
        self.authorID = authorID
        posts = StoryGrouping.posts(for: authorID, in: pixels, now: now)
        isFinished = posts.isEmpty
    }

    var current: StoredPixel? {
        guard !isFinished, posts.indices.contains(index) else { return nil }
        return posts[index]
    }

    /// Returns false after the final post. Stories do not loop back to the start.
    @discardableResult
    mutating func advance(now: Date, availableIDs: Set<UUID>? = nil) -> Bool {
        guard !isFinished else { return false }
        for candidate in (index + 1)..<posts.count where isEligible(candidate, now: now, availableIDs: availableIDs) {
            index = candidate
            return true
        }
        index = posts.count
        isFinished = true
        return false
    }

    /// At the first post, going back restarts it. Expired/deleted posts are skipped.
    @discardableResult
    mutating func previous(now: Date, availableIDs: Set<UUID>? = nil) -> Bool {
        guard !posts.isEmpty else { return false }
        let start = min(max(0, index - 1), posts.count - 1)
        for candidate in stride(from: start, through: 0, by: -1) where isEligible(candidate, now: now, availableIDs: availableIDs) {
            index = candidate
            isFinished = false
            return true
        }
        // The prior posts may have expired; restart the first remaining post.
        if let first = posts.indices.first(where: { isEligible($0, now: now, availableIDs: availableIDs) }) {
            index = first
            isFinished = false
            return true
        }
        index = posts.count
        isFinished = true
        return false
    }

    /// Keep segments legible for very large stories while the counter retains total order.
    func segmentRange(maximum: Int = 20) -> Range<Int> {
        guard !posts.isEmpty else { return 0..<0 }
        let limit = max(1, maximum)
        let first = min(index, posts.count - 1) / limit * limit
        return first..<min(posts.count, first + limit)
    }

    private func isEligible(_ index: Int, now: Date, availableIDs: Set<UUID>?) -> Bool {
        posts[index].expiresAt > now && (availableIDs?.contains(posts[index].id) ?? true)
    }
}

enum StoryPlaybackRules {
    static let defaultPhotoDuration: TimeInterval = 5
    static let maximumVideoDuration: TimeInterval = 20
    static let loadingTimeout: TimeInterval = 12
    static let failedPostDuration: TimeInterval = 1.5

    static func duration(kind: PixelKind, lifetime: PixelLifetime, videoDuration: TimeInterval? = nil) -> TimeInterval {
        if kind == .video {
            guard let videoDuration, videoDuration.isFinite, videoDuration > 0 else { return maximumVideoDuration }
            return min(maximumVideoDuration, max(0.05, videoDuration))
        }
        return lifetime.seconds ?? defaultPhotoDuration
    }

    static func deadline(startedAt: Date, duration: TimeInterval, expiresAt: Date) -> Date {
        min(startedAt.addingTimeInterval(max(0, duration)), expiresAt)
    }

    static func progress(at date: Date, startedAt: Date?, deadline: Date?) -> Double {
        guard let startedAt, let deadline else { return 0 }
        let total = deadline.timeIntervalSince(startedAt)
        guard total > 0 else { return date >= deadline ? 1 : 0 }
        return min(1, max(0, date.timeIntervalSince(startedAt) / total))
    }
}
