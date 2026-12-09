import SwiftUI
import CoreImage.CIFilterBuiltins

struct FriendsView: View {
    @EnvironmentObject private var store: PixelStore
    @EnvironmentObject private var messenger: Messenger
    @Environment(\.dismiss) private var dismiss
    @State private var invitation = ""
    @State private var candidate: PeerCard?
    @State private var codesMatch = false
    @State private var scanning = false
    @State private var error: String?
    @State private var selection: Friend?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 15) {
                        if let image = makeQRCode(store.identity.invitation) {
                            Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                                .frame(width: 174, height: 174).padding(14).background(.white, in: RoundedRectangle(cornerRadius: 22))
                        }
                        Text(store.identity.displayName).font(.title3.weight(.semibold))
                        Text(store.identity.shortFingerprint).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                        ShareLink(item: store.identity.invitation) { Label("Share invitation", systemImage: "square.and.arrow.up") }.buttonStyle(.glass)
                    }.frame(maxWidth: .infinity).padding(.vertical, 16)
                }.listRowBackground(Color.clear)
                Section {
                    Button { scanning = true } label: { Label("Scan their code", systemImage: "qrcode.viewfinder") }
                    TextField("Paste a Pixli invitation", text: $invitation, axis: .vertical)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().lineLimit(1...3)
                        .accessibilityIdentifier("pixli.invitation")
                    Button("Review invitation") { review(invitation) }.disabled(invitation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: { Text("Add a friend") } footer: { Text("Exchange invitations both ways. Compare the code with your friend before connecting.") }
                if let candidate {
                    Section {
                        Text(candidate.shortFingerprint).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        Toggle("The codes match", isOn: $codesMatch)
                        Button("Add friend") {
                            do {
                                try store.addFriend(candidate, verified: codesMatch)
                                self.candidate = nil; invitation = ""; codesMatch = false
                                PixliTheme.haptic()
                            } catch { self.error = error.localizedDescription }
                        }.disabled(!codesMatch)
                    } header: { Text("Confirm \(candidate.displayName)") } footer: { Text("Check this code on your friend's phone or through a channel you already trust. Names alone don't verify a person.") }
                }
                Section {
                    Toggle("Nearby sharing", isOn: Binding(get: { messenger.nearbyEnabled }, set: { $0 ? messenger.startNearby() : messenger.stopNearby() }))
                    if messenger.nearbyEnabled {
                        Label(messenger.status, systemImage: "dot.radiowaves.left.and.right").font(.caption).foregroundStyle(.secondary)
                        ForEach(messenger.discoveredPeers) { peer in
                            Button { messenger.connect(peer) } label: {
                                HStack {
                                    Text(peer.name).foregroundStyle(.primary)
                                    Spacer()
                                    Text(peer.isKnown ? "Connect" : "Add invitation first").font(.caption).foregroundStyle(.secondary)
                                }
                            }.disabled(!peer.isKnown)
                        }
                    }
                } header: { Text("Connect") } footer: { Text("For nearby testing, keep Pixli open on both phones with Wi-Fi and Bluetooth on. Internet delivery uses a configured mailbox.") }
                if !store.friends.isEmpty {
                    Section("Friends") {
                        ForEach(store.friends) { friend in
                            Button { selection = friend } label: {
                                HStack(spacing: 12) {
                                    PixliAvatar(name: friend.card.displayName, size: 39, imageData: friend.card.avatarJPEG)
                                    Text(friend.card.displayName).foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "checkmark.seal").foregroundStyle(PixliTheme.cyan)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Friends").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fullScreenCover(isPresented: $scanning) {
                QRScannerView(onCode: { code in scanning = false; review(code) }, onCancel: { scanning = false })
            }
            .sheet(item: $selection) { FriendDetailView(friend: $0) }
            .alert("Couldn't add friend", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
    }
    private func review(_ value: String) {
        do {
            let card = try PeerCard.parseInvitation(value)
            guard card.id != store.identity.id else { error = "That's your own invitation. Open My chat to send a Pixel to yourself."; return }
            candidate = card; codesMatch = false
        } catch { self.error = error.localizedDescription }
    }
    private func makeQRCode(_ value: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator(); filter.message = Data(value.utf8); filter.correctionLevel = "M"
        guard let output = filter.outputImage, let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

private struct FriendDetailView: View {
    @EnvironmentObject private var store: PixelStore
    @Environment(\.dismiss) private var dismiss
    let friend: Friend
    @State private var confirmRemoval = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack { Spacer(); PixliAvatar(name: friend.card.displayName, size: 78, imageData: friend.card.avatarJPEG); Spacer() }.listRowBackground(Color.clear)
                    LabeledContent("Name", value: friend.card.displayName)
                    Text(friend.card.shortFingerprint).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                Section {
                    Text("This device's encryption keys are pinned. A new phone requires a new invitation and another code check.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Remove friend", role: .destructive) { confirmRemoval = true }
                }
            }.navigationTitle("Friend").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .confirmationDialog("Remove \(friend.card.displayName)?", isPresented: $confirmRemoval, titleVisibility: .visible) {
                    Button("Remove friend and their Pixels", role: .destructive) {
                        do { try store.removeFriend(friend.id); dismiss() } catch { self.error = error.localizedDescription }
                    }
                } message: { Text("Their local Pixels and any waiting outgoing Pixels will be removed from this phone.") }
                .alert("Couldn't remove friend", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("OK") { error = nil }
                } message: { Text(error ?? "") }
        }
    }
}
