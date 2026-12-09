import Foundation

struct ChatThreadSummary: Identifiable {
    static let selfID = "self"
    let id: String
    let title: String
    let friend: Friend?
    let latest: StoredPixel?
    let count: Int
    var isSelf: Bool { id == Self.selfID }
}

/// A self-conversation is a durable view of the existing local Pixel records,
/// not a second copy of each message or a synthetic network friend.
enum ChatThreads {
    static func summaries(identity: PeerCard, friends: [Friend], pixels: [StoredPixel], query: String = "") -> [ChatThreadSummary] {
        let selfPixels = messages(threadID: ChatThreadSummary.selfID, identityID: identity.id, pixels: pixels)
        let own = ChatThreadSummary(id: ChatThreadSummary.selfID, title: "My chat", friend: nil,
                                    latest: selfPixels.last, count: selfPixels.count)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var others = friends.filter { needle.isEmpty || $0.card.displayName.localizedCaseInsensitiveContains(needle) }.map { friend in
            let threadPixels = Self.messages(threadID: friend.id, identityID: identity.id, pixels: pixels)
            return ChatThreadSummary(id: friend.id, title: friend.card.displayName, friend: friend,
                                     latest: threadPixels.last, count: threadPixels.count)
        }
        others.sort {
            let first = $0.latest?.createdAt ?? .distantPast
            let second = $1.latest?.createdAt ?? .distantPast
            if first != second { return first > second }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
        // Keep My chat reachable even when the contact list is empty or filtered.
        return [own] + others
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
        guard !pixel.outgoing, pixel.state == .available, !pixel.isStory else { return false }
        return pixel.lifetime.isPermanent || pixel.expiresAt > now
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
