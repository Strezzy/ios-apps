import Foundation
import Combine
import MultipeerConnectivity

struct NearbyPeer: Identifiable, Hashable {
    let id: String
    let name: String
    let isKnown: Bool
}

/// Foreground, pinned-contact transport. MCSession TLS and the application's signed
/// encrypted envelopes are independent layers. Discovery names are never identity proof.
@MainActor
final class Messenger: NSObject, ObservableObject {
    @Published private(set) var nearbyEnabled: Bool
    @Published private(set) var discoveredPeers: [NearbyPeer] = []
    @Published private(set) var connectedIDs: Set<String> = []
    @Published private(set) var status = "Nearby is off"
    @Published var error: String?
    @Published private(set) var queuedCount = 0
    @Published private(set) var polling = false
    @Published private(set) var localMailboxReady = false
    @Published private(set) var mailboxServer = ""

    private let store: PixelStore
    private let localPeer: MCPeerID
    private let session: MCSession
    private let relay = RelayClient()
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var peers: [String: MCPeerID] = [:]
    private var names: [String: String] = [:]
    private var peerIdentities: [MCPeerID: String] = [:]
    private var subscriptions: Set<AnyCancellable> = []
    private var foreground = true
    private var heartbeat: Task<Void, Never>?
    private var retrying = false
    private var flushingReceipts = false
    private var lastAttempt: [UUID: Date] = [:]
    private var lastInvite: [String: Date] = [:]
    private var credentials: RelayCredentials?
    private var pendingReceipts: [PendingReceipt] = []
    private var persistence: TransportPersistence?
    private static let serviceType = "pixli-share"

    init(store: PixelStore) {
        self.store = store
        self.nearbyEnabled = UserDefaults.standard.bool(forKey: "pixli.nearbyEnabled")
        let local = MCPeerID(displayName: "Pixli-" + String(store.identity.id.prefix(12)))
        localPeer = local
        session = MCSession(peer: local, securityIdentity: nil, encryptionPreference: .required)
        super.init()
        session.delegate = self
        do {
            let persistence = try TransportPersistence()
            self.persistence = persistence
            credentials = try persistence.mailbox()
            pendingReceipts = try persistence.receipts()
            localMailboxReady = credentials != nil
            mailboxServer = credentials?.server ?? ""
            // A restored credential must belong to this installation's published card.
            if let credentials, store.identity.mailboxID != credentials.id {
                try store.updateMailbox(relayURL: credentials.server, mailboxID: credentials.id, dropToken: credentials.dropToken)
            }
        } catch {
            self.error = "Delivery settings could not be opened. \(error.localizedDescription)"
        }
        store.$pixels.sink { [weak self] pixels in
            self?.queuedCount = pixels.filter { $0.outgoing && $0.state == .queued }.count
        }.store(in: &subscriptions)
        store.$friends.sink { [weak self] friends in self?.refreshDiscovered(friends: friends) }.store(in: &subscriptions)
        if nearbyEnabled { startRadio() }
        restartHeartbeat()
    }

    deinit { heartbeat?.cancel() }

    func startNearby() {
        nearbyEnabled = true
        UserDefaults.standard.set(true, forKey: "pixli.nearbyEnabled")
        if foreground { startRadio() }
        restartHeartbeat()
    }
    func stopNearby() {
        nearbyEnabled = false
        UserDefaults.standard.set(false, forKey: "pixli.nearbyEnabled")
        stopRadio()
        status = localMailboxReady ? "Internet mailbox ready" : "Nearby is off"
        restartHeartbeat()
    }
    func setForeground(_ active: Bool) {
        foreground = active
        if active {
            if nearbyEnabled { startRadio() }
            restartHeartbeat()
            Task { await retryQueued(); await refreshMailbox() }
        } else {
            stopRadio()
            heartbeat?.cancel()
            heartbeat = nil
        }
    }

    func connect(_ peer: NearbyPeer) {
        guard nearbyEnabled, foreground, let remote = peers[peer.id],
              store.friends.contains(where: { $0.id == peer.id && $0.verified }) else {
            error = "Add and verify your friend's invitation before connecting."
            return
        }
        guard !session.connectedPeers.contains(remote) else { return }
        if let last = lastInvite[peer.id], Date().timeIntervalSince(last) < 10 { return }
        lastInvite[peer.id] = Date()
        peerIdentities[remote] = peer.id
        browser?.invitePeer(remote, to: session, withContext: Data(store.identity.id.utf8), timeout: 15)
        status = "Connecting to \(peer.name)…"
    }

    func send(_ payload: PixelPayload, to card: PeerCard) async {
        error = nil
        do {
            let sent = try await deliver(payload, to: card)
            status = sent ? "Sent · awaiting delivery" : "Queued for \(card.displayName)"
        } catch {
            self.error = error.localizedDescription
            status = "Pixel queued"
        }
    }

    func retryQueued() async {
        guard foreground, !retrying else { return }
        retrying = true
        defer { retrying = false }
        await flushReceipts()
        do { try store.purgeExpired() } catch { self.error = error.localizedDescription }
        let queued = store.pixels.filter { $0.outgoing && $0.state == .queued }
        for item in queued {
            guard foreground, !Task.isCancelled else { return }
            if let previous = lastAttempt[item.id], Date().timeIntervalSince(previous) < 15 { continue }
            guard let recipientID = item.recipientID,
                  let friend = store.friends.first(where: { $0.id == recipientID && $0.verified }) else { continue }
            do {
                let payload = try store.load(item.id)
                lastAttempt[item.id] = Date()
                _ = try await deliver(payload, to: friend.card)
            } catch PixliError.expired {
                continue
            } catch PixliError.alreadyOpened {
                continue
            } catch PixliError.missingPixel {
                continue
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func configureMailbox(server: String, registrationToken: String) async throws {
        guard credentials == nil else { throw PixliError.storage("Disconnect the current mailbox before adding another.") }
        guard let persistence else { throw PixliError.storage("Delivery storage is unavailable.") }
        let mailbox = try await relay.register(server: server, registrationToken: registrationToken)
        // Save the private read capability before publishing the public drop capability.
        try persistence.saveMailbox(mailbox)
        credentials = mailbox
        try store.updateMailbox(relayURL: mailbox.server, mailboxID: mailbox.id, dropToken: mailbox.dropToken)
        localMailboxReady = true
        mailboxServer = mailbox.server
        status = "Internet mailbox ready"
        restartHeartbeat()
        await refreshMailbox()
    }

    func removeMailbox() async throws {
        guard let mailbox = credentials else { return }
        // Explicit removal revokes the old mailbox and its queued ciphertext on the host.
        try await relay.remove(mailbox)
        try store.updateMailbox(relayURL: nil, mailboxID: nil, dropToken: nil)
        try persistence?.saveMailbox(nil)
        credentials = nil
        localMailboxReady = false
        mailboxServer = ""
        status = nearbyEnabled ? "Nearby ready" : "Nearby is off"
        restartHeartbeat()
    }

    func refreshMailbox() async {
        guard foreground, !polling, let mailbox = credentials else { return }
        polling = true
        defer { polling = false }
        do {
            await flushReceipts()
            let messages = try await relay.list(mailbox)
            for message in messages {
                guard foreground, !Task.isCancelled else { return }
                guard message.bytes > 65, message.bytes <= RelayClient.maximumWireBytes,
                      UUID(uuidString: message.id) != nil else {
                    if UUID(uuidString: message.id) != nil { try await relay.acknowledge(message.id, credentials: mailbox) }
                    continue
                }
                let data = try await relay.fetch(message.id, credentials: mailbox)
                do {
                    try await receive(data, transportPeer: nil)
                    // Payload is durable locally and a retryable authenticated receipt is
                    // durable before acknowledging deletion of the mailbox copy.
                    try await relay.acknowledge(message.id, credentials: mailbox)
                } catch let problem as PixliError {
                    switch problem {
                    case .storage, .identityUnavailable: throw problem
                    default:
                        // Untrusted/expired packets cannot block the first mailbox page forever.
                        try await relay.acknowledge(message.id, credentials: mailbox)
                        self.error = "An unverifiable or expired delivery was discarded."
                    }
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func deliver(_ payload: PixelPayload, to card: PeerCard) async throws -> Bool {
        guard store.friends.contains(where: { $0.id == card.id && $0.verified }) else { throw PixliError.unknownFriend }
        let encrypted = try store.encrypt(payload, to: card)
        let bytes = Self.packet(kind: 1, sender: store.identity.id, body: encrypted)
        if let peer = peers[card.id], session.connectedPeers.contains(peer), connectedIDs.contains(card.id) {
            try session.send(bytes, toPeers: [peer], with: .reliable)
            return true
        }
        if let found = discoveredPeers.first(where: { $0.id == card.id }) { connect(found) }
        if card.relayURL != nil {
            try await relay.put(bytes, id: payload.id, to: card, expiresAt: payload.expiresAt)
            return true
        }
        return false
    }

    private func receive(_ data: Data, transportPeer: MCPeerID?) async throws {
        guard data.count > 65, data.count <= RelayClient.maximumWireBytes,
              let sender = String(data: data.subdata(in: 1..<65), encoding: .utf8),
              sender.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let friend = store.friends.first(where: { $0.id == sender && $0.verified }) else { throw PixliError.unknownFriend }
        if let transportPeer, let expected = peerIdentities[transportPeer], expected != sender { throw PixliError.invalidSignature }
        let body = data.subdata(in: 65..<data.count)
        switch data[0] {
        case 1:
            let payload = try store.decrypt(body, from: friend.card)
            _ = try store.ingest(payload, from: friend.card)
            let receipt = try store.makeReceipt(for: payload.id, to: friend.card)
            let packet = Self.packet(kind: 2, sender: store.identity.id, body: receipt)
            try retainReceipt(pixelID: payload.id, to: friend.card, bytes: packet)
            status = "Pixel received"
            await flushReceipts()
        case 2:
            _ = try store.applyReceipt(body, from: friend.card)
            status = "Delivered"
        default:
            throw PixliError.unsupportedVersion
        }
    }

    private func retainReceipt(pixelID: UUID, to card: PeerCard, bytes: Data) throws {
        guard let persistence else { throw PixliError.storage("Delivery storage is unavailable.") }
        if pendingReceipts.contains(where: { $0.pixelID == pixelID && $0.recipientID == card.id }) { return }
        var updated = pendingReceipts.filter { $0.expiresAt > Date() }
        updated.append(PendingReceipt(transportID: UUID(), pixelID: pixelID, recipientID: card.id, bytes: bytes,
                                      expiresAt: Date().addingTimeInterval(PixelPayload.maximumTransitAge)))
        try persistence.saveReceipts(updated)
        pendingReceipts = updated
    }

    private func flushReceipts() async {
        guard foreground, !flushingReceipts else { return }
        flushingReceipts = true
        defer { flushingReceipts = false }
        for receipt in pendingReceipts {
            guard foreground, !Task.isCancelled else { return }
            guard let friend = store.friends.first(where: { $0.id == receipt.recipientID && $0.verified }) else { continue }
            do {
                if receipt.expiresAt <= Date() {
                    try forgetReceipt(receipt.transportID)
                    continue
                }
                if let peer = peers[friend.id], session.connectedPeers.contains(peer) {
                    try session.send(receipt.bytes, toPeers: [peer], with: .reliable)
                    // The sender retains its durable outbox until verifying this receipt.
                    // If this send is lost, retrying the original Pixel causes another
                    // receipt from our persisted incoming/tombstone record.
                    try forgetReceipt(receipt.transportID)
                    continue
                }
                if friend.card.relayURL != nil {
                    try await relay.put(receipt.bytes, id: receipt.transportID, to: friend.card, expiresAt: receipt.expiresAt)
                    try forgetReceipt(receipt.transportID)
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func forgetReceipt(_ id: UUID) throws {
        let updated = pendingReceipts.filter { $0.transportID != id }
        try persistence?.saveReceipts(updated)
        pendingReceipts = updated
    }
    private static func packet(kind: UInt8, sender: String, body: Data) -> Data {
        var result = Data([kind])
        result.append(Data(sender.utf8))
        result.append(body)
        return result
    }

    private func startRadio() {
        guard advertiser == nil, foreground, nearbyEnabled else { return }
        let ad = MCNearbyServiceAdvertiser(peer: localPeer,
                                          discoveryInfo: ["id": store.identity.id, "name": store.identity.displayName, "v": "1"],
                                          serviceType: Self.serviceType)
        ad.delegate = self
        advertiser = ad
        let search = MCNearbyServiceBrowser(peer: localPeer, serviceType: Self.serviceType)
        search.delegate = self
        browser = search
        ad.startAdvertisingPeer()
        search.startBrowsingForPeers()
        status = "Looking for friends nearby"
    }
    private func stopRadio() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        advertiser = nil
        browser = nil
        session.disconnect()
        peers.removeAll()
        names.removeAll()
        peerIdentities.removeAll()
        connectedIDs.removeAll()
        discoveredPeers.removeAll()
        lastInvite.removeAll()
    }
    private func refreshDiscovered(friends: [Friend]? = nil) {
        let contacts = friends ?? store.friends
        discoveredPeers = peers.keys.map { id in
            let friend = contacts.first { $0.id == id }
            return NearbyPeer(id: id, name: friend?.card.displayName ?? names[id] ?? "Pixli nearby",
                              isKnown: friend?.verified == true)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    private func restartHeartbeat() {
        heartbeat?.cancel()
        guard foreground, nearbyEnabled || credentials != nil else { heartbeat = nil; return }
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 6_000_000_000) } catch { return }
                guard let self, self.foreground else { return }
                await self.retryQueued()
                await self.refreshMailbox()
            }
        }
    }
}

extension Messenger: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        guard let info, info["v"] == "1", let id = info["id"], id.count == 64,
              id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return }
        Task { @MainActor [weak self] in
            guard let self, self.nearbyEnabled, self.foreground, id != self.store.identity.id else { return }
            self.peers[id] = peerID
            self.peerIdentities[peerID] = id
            self.names[id] = String((info["name"] ?? "Pixli nearby").prefix(40))
            self.refreshDiscovered()
            // Exactly one side invites automatically, preventing simultaneous MC invites.
            if self.store.identity.id < id, let known = self.discoveredPeers.first(where: { $0.id == id && $0.isKnown }) {
                self.connect(known)
            }
        }
    }
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor [weak self] in
            guard let self, let id = self.peerIdentities[peerID] else { return }
            if !self.session.connectedPeers.contains(peerID) {
                self.peers.removeValue(forKey: id)
                self.peerIdentities.removeValue(forKey: peerID)
                self.connectedIDs.remove(id)
                self.refreshDiscovered()
            }
        }
    }
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        Task { @MainActor [weak self] in self?.error = "Nearby discovery could not start. Check Local Network access in Settings. \(error.localizedDescription)" }
    }
}

extension Messenger: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                               withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        Task { @MainActor [weak self] in
            guard let self, self.nearbyEnabled, self.foreground,
                  let context, context.count == 64, let id = String(data: context, encoding: .utf8),
                  self.store.friends.contains(where: { $0.id == id && $0.verified }) else {
                invitationHandler(false, nil)
                return
            }
            self.peers[id] = peerID
            self.peerIdentities[peerID] = id
            self.refreshDiscovered()
            invitationHandler(true, self.session)
        }
    }
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        Task { @MainActor [weak self] in self?.error = "Nearby sharing could not start. \(error.localizedDescription)" }
    }
}

extension Messenger: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor [weak self] in
            guard let self, let id = self.peerIdentities[peerID] else { return }
            switch state {
            case .connected:
                self.connectedIDs.insert(id)
                self.lastAttempt.removeAll()
                self.status = "Connected nearby"
                await self.retryQueued()
            case .notConnected:
                self.connectedIDs.remove(id)
                if self.nearbyEnabled { self.status = "Looking for friends nearby" }
            case .connecting: break
            @unknown default: break
            }
        }
    }
    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard data.count <= RelayClient.maximumWireBytes else { return }
        Task { @MainActor [weak self] in
            guard let self, self.foreground else { return }
            do { try await self.receive(data, transportPeer: peerID) }
            catch { self.error = error.localizedDescription }
        }
    }
    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) { stream.close() }
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) { progress.cancel() }
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        if let localURL { try? FileManager.default.removeItem(at: localURL) }
    }
}
