import Foundation

struct ChatThreadSummary: Identifiable {
    static let selfID = "self"
    let id: String
    let title: String
    let friend: Friend?
    let latest: StoredPixel?
    let count: Int
    let unreadMediaCount: Int
    let unreadTextCount: Int
    let newestUnreadKind: PixelKind?
    let newestPhoto: StoredPixel?
    let latestReceivedText: StoredPixel?
    var isSelf: Bool { id == Self.selfID }
    var isPinned: Bool { friend?.isPinned == true }
    var hasUnreadMedia: Bool { unreadMediaCount > 0 }
    var hasUnreadText: Bool { unreadTextCount > 0 }
}

/// A self-conversation is a durable view of the existing local Pixel records,
/// not a second copy of each message or a synthetic network friend.
enum ChatThreads {
    static func summaries(identity: PeerCard, friends: [Friend], pixels: [StoredPixel], query: String = "", now: Date = Date()) -> [ChatThreadSummary] {
        let selfPixels = messages(threadID: ChatThreadSummary.selfID, identityID: identity.id, pixels: pixels)
        let own = summary(id: ChatThreadSummary.selfID, title: "My chat", friend: nil, pixels: selfPixels, now: now)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var others = friends.filter { needle.isEmpty || $0.card.displayName.localizedCaseInsensitiveContains(needle) }.map { friend in
            let threadPixels = Self.messages(threadID: friend.id, identityID: identity.id, pixels: pixels)
            return summary(id: friend.id, title: friend.card.displayName, friend: friend, pixels: threadPixels, now: now)
        }
        others.sort {
            if $0.isPinned != $1.isPinned { return $0.isPinned }
            if let firstPin = $0.friend?.pinnedAt, let secondPin = $1.friend?.pinnedAt, firstPin != secondPin {
                return firstPin > secondPin
            }
            let first = $0.latest?.createdAt ?? .distantPast
            let second = $1.latest?.createdAt ?? .distantPast
            if first != second { return first > second }
            let names = $0.title.localizedCaseInsensitiveCompare($1.title)
            if names != .orderedSame { return names == .orderedAscending }
            return $0.id < $1.id
        }
        // Pins lead the inbox; My chat remains visible even with no matching friends.
        return others.filter(\.isPinned) + [own] + others.filter { !$0.isPinned }
    }

    private static func summary(id: String, title: String, friend: Friend?, pixels: [StoredPixel], now: Date) -> ChatThreadSummary {
        let eligible = pixels.filter { $0.canOpenInChat(at: now) }
        // Local saves are sent to yourself, so they do not create received-message badges.
        let unread = id == ChatThreadSummary.selfID ? [] : eligible.filter { $0.isUnreadInChat(at: now) }
        return ChatThreadSummary(id: id, title: title, friend: friend, latest: pixels.last, count: pixels.count,
                                 unreadMediaCount: unread.filter { $0.kind != .text }.count,
                                 unreadTextCount: unread.filter { $0.kind == .text }.count,
                                 newestUnreadKind: unread.last?.kind,
                                 newestPhoto: eligible.last { $0.kind == .photo && $0.openedAt == nil },
                                 latestReceivedText: eligible.last { $0.kind == .text })
    }

    static func messages(threadID: String, identityID: String, pixels: [StoredPixel]) -> [StoredPixel] {
        pixels.filter { pixel in
            guard !pixel.isStory else { return false }
            if threadID == ChatThreadSummary.selfID {
                return !pixel.outgoing && pixel.senderID == identityID && pixel.recipientID == identityID
            }
            return pixel.outgoing ? pixel.recipientID == threadID : pixel.senderID == threadID
        }.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    static func canOpen(_ pixel: StoredPixel, now: Date = Date()) -> Bool {
        pixel.canOpenInChat(at: now)
    }

    static func kindTitle(_ pixel: StoredPixel) -> String {
        switch pixel.kind { case .photo: return "Photo"; case .video: return "Video"; case .text: return "Text" }
    }

    static func stateTitle(_ pixel: StoredPixel) -> String {
        if pixel.outgoing {
            switch pixel.state {
            case .queued: return "Waiting to deliver"
            case .delivered: return "Delivered"
            case .opened: return "Removed"
            case .available, .viewing: return "Sent"
            }
        }
        switch pixel.state {
        case .available: return pixel.lifetime.isPermanent ? "Saved Pixel" : "New Pixel"
        case .viewing: return "Viewing"
        case .opened: return "Opened · gone"
        case .queued: return "Waiting to deliver"
        case .delivered: return "Delivered"
        }
    }

    static func preview(_ pixel: StoredPixel, isSelf: Bool) -> String {
        let prefix = (pixel.outgoing || isSelf) ? "You · " : ""
        if pixel.state == .opened || pixel.state == .viewing {
            return prefix + stateTitle(pixel)
        }
        return prefix + kindTitle(pixel) + " · " + stateTitle(pixel)
    }
}
