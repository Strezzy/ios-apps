import SwiftUI
import PhotosUI

struct SettingsView: View {
    @EnvironmentObject private var store: PixelStore
    @EnvironmentObject private var messenger: Messenger
    @Environment(\.dismiss) private var dismiss
    @AppStorage("pixli.hidePermanentNotice") private var hidePermanentNotice = false
    @State private var name = ""
    @State private var showFriends = false
    @State private var error: String?
    @State private var photoSelection: PhotosPickerItem?
    @State private var photoTask: Task<Void, Never>?
    @State private var photoRequestID: UUID?
    @State private var importingPhoto = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 13) {
                        Image("PixliMark").resizable().scaledToFill().frame(width: 84, height: 84)
                            .clipShape(RoundedRectangle(cornerRadius: 25))
                        Text("pixli").font(.system(size: 30, weight: .bold, design: .rounded)).tracking(-1.2)
                    }.frame(maxWidth: .infinity).padding(.vertical, 12)
                }.listRowBackground(Color.clear)
                Section {
                    HStack(spacing: 15) {
                        PixliAvatar(name: store.identity.displayName, size: 58, isSelf: true, imageData: store.identity.avatarJPEG)
                        PhotosPicker(selection: $photoSelection, matching: .images, preferredItemEncoding: .current) {
                            HStack {
                                Text(importingPhoto ? "Preparing photo…" : "Change profile photo")
                                if importingPhoto { ProgressView() }
                            }
                        }
                        .disabled(importingPhoto)
                        .accessibilityIdentifier("pixli.profile.photo")
                    }.padding(.vertical, 4)
                    if store.identity.avatarJPEG != nil {
                        Button("Remove profile photo", role: .destructive) {
                            cancelPhotoImport()
                            do { try store.updateAvatar(nil) } catch { self.error = error.localizedDescription }
                        }.accessibilityIdentifier("pixli.profile.removePhoto")
                    }
                    TextField("Your name", text: $name).submitLabel(.done).onSubmit(saveName)
                        .accessibilityIdentifier("pixli.profile.name")
                    Button { saveName(); if error == nil { showFriends = true } } label: { Label("Friends & invitation", systemImage: "person.2") }
                } header: { Text("You") } footer: {
                    Text("Your name and profile photo update for friends with your next Pixel.")
                }
                Section("Sharing") {
                    Toggle("Nearby sharing", isOn: Binding(get: { messenger.nearbyEnabled }, set: { $0 ? messenger.startNearby() : messenger.stopNearby() }))
                    NavigationLink { RelaySettingsView() } label: {
                        HStack {
                            Text("Internet mailbox")
                            Spacer()
                            Text(messenger.localMailboxReady ? "Connected" : "Not configured").foregroundStyle(.secondary).font(.subheadline)
                        }
                    }
                    if messenger.queuedCount > 0 {
                        Button("Retry \(messenger.queuedCount) waiting Pixels") { Task { await messenger.retryQueued() } }
                    }
                }
                Section {
                    Toggle("Show Permanent reminder", isOn: Binding(get: { !hidePermanentNotice }, set: { hidePermanentNotice = !$0 }))
                } header: { Text("Privacy") } footer: {
                    Text("Disappearing Pixels and Stories close during screen recording or sharing. iOS reports individual screenshots after capture, so Pixli cannot replace the saved screenshot.")
                }
                Section {
                    NavigationLink("How privacy works") { PrivacyDetailsView() }
                    LabeledContent("Version", value: versionLabel)
                    Link("Source & testing notes", destination: URL(string: "https://github.com/Strezzy/ios-apps/tree/main/Pixli")!)
                }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { saveName(); if error == nil { dismiss() } } } }
            .onAppear { name = store.identity.displayName }
            .onChange(of: photoSelection) { _, item in if let item { importPhoto(item) } }
            .onDisappear { cancelPhotoImport() }
            .sheet(isPresented: $showFriends) { FriendsView() }
            .alert("Couldn't save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
    }
    private var versionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) · Build \(build)"
    }
    private func saveName() {
        guard name != store.identity.displayName else { return }
        do { try store.updateDisplayName(name) } catch { self.error = error.localizedDescription }
    }
    private func importPhoto(_ item: PhotosPickerItem) {
        cancelPhotoImport()
        let token = UUID()
        photoRequestID = token; importingPhoto = true
        photoTask = Task { @MainActor in
            defer {
                if photoRequestID == token {
                    importingPhoto = false; photoSelection = nil; photoRequestID = nil; photoTask = nil
                }
            }
            do {
                guard let imported = try await item.loadTransferable(type: ImportedPixelMedia.self) else { throw PixliError.invalidAvatar }
                guard !Task.isCancelled, photoRequestID == token else { return }
                let bytes = imported.data
                let jpeg = try await Task.detached(priority: .utility) { try ProfilePhoto.prepare(bytes) }.value
                guard !Task.isCancelled, photoRequestID == token else { return }
                try store.updateAvatar(jpeg)
                PixliTheme.haptic()
            } catch {
                guard !Task.isCancelled, photoRequestID == token else { return }
                self.error = error.localizedDescription
            }
        }
    }
    private func cancelPhotoImport() {
        photoRequestID = nil; photoTask?.cancel(); photoTask = nil
        importingPhoto = false; photoSelection = nil
    }
}

private struct RelaySettingsView: View {
    @EnvironmentObject private var messenger: Messenger
    @State private var server = ""
    @State private var token = ""
    @State private var connecting = false
    @State private var message: String?
    @State private var remove = false
    var body: some View {
        Form {
            Section {
                Text("Connect your own Pixli mailbox for delivery when a friend isn't nearby. Share updated invitations after connecting.")
                    .font(.subheadline).foregroundStyle(.secondary)
                TextField("https://your-mailbox.example", text: $server)
                    .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Server invitation key", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button { connect() } label: {
                    if connecting { ProgressView() } else { Text("Connect mailbox") }
                }.disabled(connecting || server.isEmpty || token.isEmpty || messenger.localMailboxReady)
            } footer: { Text("Mailbox access stays in this device's Keychain. The server holds encrypted packets, with a time limit and deletion after delivery. In this build, Pixli checks for messages while open. Push delivery is not configured.") }
            if messenger.localMailboxReady {
                Section("Connected") {
                    Text(messenger.mailboxServer).font(.footnote).textSelection(.enabled)
                    Button("Check for Pixels") { Task { await messenger.refreshMailbox() } }.disabled(messenger.polling)
                    Button("Remove mailbox", role: .destructive) { remove = true }
                }
            }
            Section {
                Link("Mailbox setup guide", destination: URL(string: "https://github.com/Strezzy/ios-apps/tree/main/Pixli/Server")!)
            }
        }
        .navigationTitle("Internet mailbox").navigationBarTitleDisplayMode(.inline)
        .onAppear { server = messenger.mailboxServer }
        .alert("Mailbox", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
        .confirmationDialog("Remove this mailbox?", isPresented: $remove, titleVisibility: .visible) {
            Button("Remove mailbox", role: .destructive) {
                Task { @MainActor in
                    do { try await messenger.removeMailbox(); server = ""; token = "" }
                    catch { message = error.localizedDescription }
                }
            }
        } message: { Text("Waiting packets on the server will be deleted. Share a new invitation if you reconnect later.") }
    }
    private func connect() {
        connecting = true
        Task { @MainActor in
            defer { connecting = false }
            do {
                try await messenger.configureMailbox(server: server, registrationToken: token)
                token = ""; message = "Connected. Exchange fresh invitations with your friends so they can reach this mailbox."
            } catch { message = error.localizedDescription }
        }
    }
}

private struct PrivacyDetailsView: View {
    var body: some View {
        List {
            Section("Your Pixels") {
                Text("Photos, videos and text are encrypted on your phone and encrypted for the recipient before transmission. Friends verify their device keys when exchanging invitations.")
                Text("Disappearing Pixels are consumed before viewing begins. Closing, timing out or leaving the app ends the view and removes the local file and its encryption key. Permanent Pixels can be reopened and downloaded. Stories expire after 24 hours.")
                Text("The inbox can show a pixelated hint of an unopened photo and a short text preview without starting the viewing timer. Photo hints clear after viewing. Disappearing text previews clear when opened or expired; Permanent text stays available. Inbox previews are hidden during screen recording or sharing and are not saved as separate files.")
            }
            Section("What this preview does") {
                Text("Nearby transfer works while both apps are open. A self-hosted HTTPS mailbox can hold encrypted packets for offline delivery; this preview retrieves them in the foreground. There is no public Pixli service or push notification service yet.")
                Text("No ads, recommendation feed, analytics SDK or contact-book upload is included.")
            }
            Section("Limits") {
                Text("This is a development preview, and the messaging protocol has not had an independent security audit. It does not yet have a ratcheting protocol or multi-device recovery.")
                Text("Deletion limits access through Pixli. It cannot recall an exported file, guarantee physical erasure of flash storage, or prevent a recipient photographing the screen. Screen recording is detected and disappearing viewers close. Individual screenshots cannot reliably be blocked or replaced.")
                Text("A mailbox operator can still observe connection times, IP addresses and packet sizes. No message content is included in notification payloads; push delivery is not active in this build.")
            }
        }.font(.subheadline).navigationTitle("Privacy").navigationBarTitleDisplayMode(.inline)
    }
}
