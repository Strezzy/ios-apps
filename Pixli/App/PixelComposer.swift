import SwiftUI

/// Capture becomes a draft in this same tab. Recipients and view time are
/// edited in place; no second capture screen or recipient sheet is presented.
struct PixelComposer: View {
    @EnvironmentObject private var store: PixelStore
    @EnvironmentObject private var messenger: Messenger
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("pixli.lastLifetime") private var lastLifetime = 5
    @AppStorage("pixli.hidePermanentNotice") private var hidePermanentNotice = false
    let media: CapturedMedia
    var initialRecipientID: String? = nil
    var initialStory = false
    let onDiscard: () -> Void
    let onSent: (Bool) -> Void
    @State private var lifetime = PixelLifetime.five
    @State private var isStory = false
    @State private var showWheel = false
    @State private var selected = Set<String>()
    @State private var prepared = false
    @State private var choseRecipients = false
    @State private var sending = false
    @State private var savedSelf = false
    @State private var queuedRecipients = Set<String>()
    @State private var notice: ComposerNotice?

    private var selectionLocked: Bool { sending || savedSelf || !queuedRecipients.isEmpty }
    private var friends: [Friend] { store.friends.filter(\.verified) }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                header
                Spacer(minLength: 20)
                VStack(spacing: 17) {
                    destinationPicker
                    if showWheel { durationEditor.transition(.opacity.combined(with: .scale(scale: 0.97))) }
                    else {
                        recipients.transition(.opacity)
                        sendButton
                        Text(isStory ? audienceExplanation : lifetimeExplanation)
                            .font(.caption).foregroundStyle(.white.opacity(0.72))
                            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 22).padding(.top, 30).padding(.bottom, 22)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            GeometryReader { proxy in
                ZStack {
                    Color.black
                    MediaSurface(data: media.data, kind: media.kind, filename: media.filename,
                                 playing: scenePhase == .active, filling: true)
                    LinearGradient(colors: [.black.opacity(0.48), .clear, .clear, .black.opacity(0.78)],
                                   startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
            }
            .ignoresSafeArea(.container)
        }
        .preferredColorScheme(.dark)
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: showWheel)
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: isStory)
        .onAppear {
            guard !prepared else { return }
            prepared = true; isStory = initialStory
            lifetime = PixelLifetime(rawValue: lastLifetime) ?? .five
            if let initialRecipientID,
               initialRecipientID == "self" || friends.contains(where: { $0.id == initialRecipientID }) {
                selected = [initialRecipientID]; choseRecipients = true
            } else { selected = ["self"] }
        }
        .onChange(of: lifetime) { old, value in
            lastLifetime = value.rawValue; PixliTheme.haptic()
            if value.isPermanent && !old.isPermanent && !hidePermanentNotice { notice = .permanent }
        }
        .alert(item: $notice) { value in
            switch value {
            case .permanent:
                return Alert(title: Text("This Pixel can be kept"),
                    message: Text("The recipient can reopen it, keep it until they delete it, and download the original full-quality file. A downloaded copy is theirs to keep."),
                    primaryButton: .default(Text("Don't show again")) { hidePermanentNotice = true },
                    secondaryButton: .cancel(Text("OK")))
            case .failure(let message):
                return Alert(title: Text("Couldn't finish sending"), message: Text(message),
                             dismissButton: .default(Text("OK")))
            }
        }
    }

    private var header: some View {
        HStack {
            GlassIconButton(symbol: "xmark", label: selectionLocked ? "Close draft" : "Discard Pixel",
                            tint: .white, action: onDiscard)
                .disabled(sending).accessibilityIdentifier("pixli.composer.close")
            Spacer()
            Button {
                showWheel.toggle(); PixliTheme.haptic()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: isStory ? "clock" : "timer")
                    Text(isStory ? "24h" : lifetime.title).font(.subheadline.weight(.semibold))
                }.foregroundStyle(.white).padding(.horizontal, 16).frame(height: 46)
            }
            .buttonStyle(.plain).pixliGlass(in: Capsule(), interactive: true)
            .disabled(isStory || selectionLocked).accessibilityLabel("View duration")
            .accessibilityIdentifier("pixli.duration")
        }
        .overlay {
            Text("New Pixel").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                .accessibilityIdentifier("pixli.composer").allowsHitTesting(false)
        }
        .padding(.horizontal, 20).padding(.top, 12)
    }

    private var destinationPicker: some View {
        HStack(spacing: 5) {
            destinationButton("Send a Pixel", symbol: "paperplane", story: false)
            destinationButton("My story", symbol: "circle.dashed", story: true)
        }.padding(5).pixliGlass(in: Capsule())
    }

    private func destinationButton(_ title: String, symbol: String, story: Bool) -> some View {
        Button {
            isStory = story; showWheel = false; PixliTheme.haptic()
        } label: {
            Label(title, systemImage: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isStory == story ? .white : .white.opacity(0.55))
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(isStory == story ? PixliTheme.cyan.opacity(0.28) : .clear, in: Capsule())
        }
        .buttonStyle(.plain).disabled(selectionLocked)
        .accessibilityIdentifier(story ? "pixli.destination.story" : "pixli.destination.pixel")
        .accessibilityAddTraits(isStory == story ? .isSelected : [])
    }

    private var recipients: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(isStory ? "Who can see it" : "Send to")
                .font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.7))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 19) {
                    recipient(id: "self", name: isStory ? "Only me" : "My chat", isSelf: true)
                    ForEach(friends) { friend in
                        recipient(id: friend.id, name: friend.card.displayName, isSelf: false)
                    }
                }.padding(.horizontal, 3).padding(.vertical, 5)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func recipient(id: String, name: String, isSelf: Bool) -> some View {
        let chosen = selected.contains(id)
        return Button {
            guard !selectionLocked else { return }
            if !choseRecipients && id != "self" { selected.remove("self") }
            choseRecipients = true
            if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
            PixliTheme.haptic()
        } label: {
            VStack(spacing: 9) {
                PixliAvatar(name: name, size: 52, isSelf: isSelf,
                            imageData: isSelf ? store.identity.avatarJPEG : friends.first(where: { $0.id == id })?.card.avatarJPEG)
                    .padding(4)
                    .pixliGlass(in: Circle(), interactive: true)
                    .overlay(Circle().stroke(chosen ? PixliTheme.cyan : .white.opacity(0.18), lineWidth: chosen ? 2 : 1))
                    .overlay(alignment: .bottomTrailing) {
                        if chosen {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(PixliTheme.cyan, Color.black)
                        }
                    }
                Text(name).font(.caption.weight(chosen ? .semibold : .regular))
                    .foregroundStyle(chosen ? .white : .white.opacity(0.6)).lineLimit(1).frame(width: 70)
            }
        }.buttonStyle(.plain).disabled(selectionLocked)
            .accessibilityLabel(name).accessibilityAddTraits(chosen ? .isSelected : [])
            .accessibilityIdentifier("pixli.recipient.\(id)")
    }

    private var durationEditor: some View {
        VStack(spacing: 10) {
            Picker("View time", selection: $lifetime) {
                ForEach(PixelLifetime.allCases, id: \.rawValue) { value in
                    Text(value.isPermanent ? "Permanent" : (value == .untilClosed ? "∞ Until closed" : value.accessibilityTitle))
                        .tag(value)
                }
            }.pickerStyle(.wheel).frame(height: 175)
                .pixliGlass(in: RoundedRectangle(cornerRadius: 26))
                .accessibilityIdentifier("pixli.duration.wheel")
            Text(lifetimeExplanation).font(.caption).foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center).frame(minHeight: 30)
            Button("Done") { showWheel = false }
                .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 48)
                .buttonStyle(.glassProminent).tint(PixliTheme.cyan)
                .accessibilityIdentifier("pixli.duration.done")
        }
    }

    private var sendButton: some View {
        Button { send() } label: {
            HStack(spacing: 10) {
                if sending { ProgressView().tint(.white) }
                Text(sending ? "Sending" : (isStory ? "Post story" : "Send Pixel"))
                    .font(.system(size: 17, weight: .semibold))
                if !sending { Image(systemName: "arrow.up.right").fontWeight(.semibold) }
            }.frame(maxWidth: .infinity).frame(height: 56)
        }
        .buttonStyle(.glassProminent).tint(PixliTheme.cyan)
        .disabled(selected.isEmpty || sending).accessibilityIdentifier("pixli.send.confirm")
    }

    private var lifetimeExplanation: String {
        if lifetime.isPermanent { return "Can be reopened and downloaded in original quality." }
        if lifetime == .untilClosed { return "View as long as you like. Gone when closed." }
        return "One viewing. Gone after \(Int(lifetime.seconds ?? 5)) seconds or when closed."
    }
    private var audienceExplanation: String {
        let count = selected.filter { $0 != "self" }.count
        if count == 0 { return "Only you can see this story. It expires after 24 hours." }
        return "Visible to \(count == 1 ? "this friend" : "these \(count) friends") for 24 hours."
    }

    private func send() {
        guard !sending, !selected.isEmpty else { return }
        sending = true
        Task { @MainActor in
            defer { sending = false }
            do {
                let availableFriends = friends
                let remainingIDs = selected.subtracting(queuedRecipients).subtracting(["self"])
                guard remainingIDs.isSubset(of: Set(availableFriends.map(\.id))) else {
                    throw PixliError.storage("A selected friend is no longer available. Close this draft and choose the audience again.")
                }
                if (selected.contains("self") || isStory) && !savedSelf {
                    _ = try store.saveForSelf(data: media.data, kind: media.kind, filename: media.filename,
                                             lifetime: lifetime, isStory: isStory)
                    savedSelf = true
                }
                for friend in availableFriends where remainingIDs.contains(friend.id) {
                    let payload = try store.compose(data: media.data, kind: media.kind, filename: media.filename,
                                                    lifetime: lifetime, isStory: isStory, recipientID: friend.id)
                    queuedRecipients.insert(friend.id)
                    await messenger.send(payload, to: friend.card)
                }
                PixliTheme.haptic(); onSent(isStory)
            } catch { notice = .failure(error.localizedDescription) }
        }
    }
}

private enum ComposerNotice: Identifiable {
    case permanent
    case failure(String)
    var id: String { switch self { case .permanent: "permanent"; case .failure: "failure" } }
}
