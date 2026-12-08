import SwiftUI
import AVKit

struct PixelComposer: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("pixli.lastLifetime") private var lastLifetime = 5
    @AppStorage("pixli.hidePermanentNotice") private var hidePermanentNotice = false
    let media: CapturedMedia
    let onSent: (Bool) -> Void
    @State private var lifetime = PixelLifetime.five
    @State private var showWheel = false
    @State private var showPermanentNotice = false
    @State private var showRecipients = false
    @State private var isStory = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            MediaSurface(data: media.data, kind: media.kind, filename: media.filename, playing: true)
                .ignoresSafeArea(edges: .horizontal)
            VStack {
                HStack {
                    GlassIconButton(symbol: "xmark", label: "Discard Pixel", tint: .white) { dismiss() }
                    Spacer()
                    Text("New Pixel").font(.headline).foregroundStyle(.white)
                    Spacer()
                    GlassIconButton(symbol: isStory ? "circle.dashed.inset.filled" : "timer", label: "View duration", tint: .white) { showWheel = true }
                        .accessibilityIdentifier("pixli.duration")
                }.padding(.horizontal, 20).padding(.top, 12)
                Spacer()
                VStack(spacing: 16) {
                    HStack(spacing: 4) {
                        destinationButton("Pixel", story: false)
                        destinationButton("Story", story: true)
                    }.padding(4).pixliGlass(in: Capsule())
                    HStack(spacing: 12) {
                        Button { showWheel = true } label: {
                            HStack(spacing: 8) {
                                Image(systemName: isStory ? "clock" : (lifetime.isPermanent ? "arrow.down.to.line" : "timer"))
                                Text(isStory ? "24 hours" : lifetime.title).font(.subheadline.weight(.semibold))
                            }.foregroundStyle(.white).padding(.horizontal, 18).frame(height: 54)
                        }.buttonStyle(.plain).pixliGlass(in: Capsule(), interactive: true)
                            .disabled(isStory).accessibilityIdentifier("pixli.duration.label")
                        Button { showRecipients = true } label: {
                            HStack(spacing: 12) {
                                Text("Send to").font(.system(size: 17, weight: .semibold))
                                Image(systemName: "arrow.up.right").font(.system(size: 17, weight: .semibold))
                            }.frame(maxWidth: .infinity).frame(height: 54)
                        }.buttonStyle(.glassProminent).tint(PixliTheme.cyan)
                            .accessibilityIdentifier("pixli.send.choose")
                    }
                    Text(isStory ? "Visible to the friends you choose for 24 hours." : lifetimeExplanation)
                        .font(.caption).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
                }.padding(22).padding(.bottom, 12)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { lifetime = PixelLifetime(rawValue: lastLifetime) ?? .five }
        .sheet(isPresented: $showWheel) {
            VStack(spacing: 8) {
                Text("View time").font(.headline).padding(.top, 20)
                Picker("View time", selection: $lifetime) {
                    ForEach(PixelLifetime.allCases, id: \.rawValue) { value in
                        Text(value.isPermanent ? "Permanent" : (value == .untilClosed ? "∞ Until closed" : value.accessibilityTitle))
                            .tag(value)
                    }
                }.pickerStyle(.wheel).frame(height: 175).accessibilityIdentifier("pixli.duration.wheel")
                Text(lifetimeExplanation).font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 25)
                Button("Done") { showWheel = false }.buttonStyle(.glassProminent).padding(.top, 8)
            }.padding(.bottom, 20).presentationDetents([.height(325)]).presentationDragIndicator(.visible)
                .alert("This Pixel can be kept", isPresented: $showPermanentNotice) {
                    Button("Don't show again") { hidePermanentNotice = true }
                    Button("OK", role: .cancel) { }
                } message: {
                    Text("The recipient can reopen it, keep it until they delete it, and download the original full-quality file. A downloaded copy is theirs to keep.")
                }
        }
        .onChange(of: lifetime) { old, value in
            lastLifetime = value.rawValue; PixliTheme.haptic()
            if value.isPermanent && !old.isPermanent && !hidePermanentNotice { showPermanentNotice = true }
        }
        .sheet(isPresented: $showRecipients) {
            SendPixelSheet(media: media, lifetime: lifetime, isStory: isStory) {
                showRecipients = false
                onSent(isStory)
            }
        }
    }
    private var lifetimeExplanation: String {
        if lifetime.isPermanent { return "Can be reopened and downloaded in original quality." }
        if lifetime == .untilClosed { return "View for as long as you like. Gone when closed." }
        return "One viewing. Gone after \(Int(lifetime.seconds ?? 5)) seconds or when closed."
    }
    private func destinationButton(_ title: String, story: Bool) -> some View {
        Button { isStory = story; PixliTheme.haptic() } label: {
            Text(title).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(isStory == story ? 1 : 0.5))
                .padding(.horizontal, 26).padding(.vertical, 10)
                .background(isStory == story ? Color.white.opacity(0.14) : Color.clear, in: Capsule())
        }.buttonStyle(.plain)
    }
}

struct SendPixelSheet: View {
    @EnvironmentObject private var store: PixelStore
    @EnvironmentObject private var messenger: Messenger
    @Environment(\.dismiss) private var dismiss
    let media: CapturedMedia
    let lifetime: PixelLifetime
    let isStory: Bool
    let onSent: () -> Void
    @State private var selected = Set<String>()
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    recipientRow(id: "self", name: "Just me", subtitle: "Try this Pixel on your phone", isSelf: true)
                }
                if !store.friends.isEmpty {
                    Section("Friends") {
                        ForEach(store.friends) { friend in
                            recipientRow(id: friend.id, name: friend.card.displayName,
                                subtitle: messenger.connectedIDs.contains(friend.id) ? "Connected" : "Queues until delivery", isSelf: false)
                        }
                    }
                }
                Section {
                    Text(isStory ? "Stories go only to the people you select and expire after 24 hours." : "Offline Pixels wait encrypted on your phone until a direct connection or your configured mailbox is available.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(isStory ? "Share story" : "Send Pixel").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(sending) }
                ToolbarItem(placement: .confirmationAction) {
                    Button { send() } label: { if sending { ProgressView() } else { Text("Send").fontWeight(.semibold) } }
                        .disabled(selected.isEmpty || sending).accessibilityIdentifier("pixli.send.confirm")
                }
            }
            .onAppear { if store.friends.isEmpty { selected.insert("self") } }
            .alert("Couldn't send Pixel", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
    }
    private func recipientRow(id: String, name: String, subtitle: String, isSelf: Bool) -> some View {
        Button {
            if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
            PixliTheme.haptic()
        } label: {
            HStack(spacing: 14) {
                PixliAvatar(name: name, size: 44, isSelf: isSelf)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.body.weight(.medium)).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: selected.contains(id) ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected.contains(id) ? PixliTheme.cyan : .secondary)
            }.padding(.vertical, 6)
        }.buttonStyle(.plain)
    }
    private func send() {
        sending = true
        Task { @MainActor in
            do {
                if selected.contains("self") || isStory {
                    _ = try store.saveForSelf(data: media.data, kind: media.kind, filename: media.filename,
                                             lifetime: lifetime, isStory: isStory)
                }
                for friend in store.friends where selected.contains(friend.id) {
                    let payload = try store.compose(data: media.data, kind: media.kind, filename: media.filename,
                                                    lifetime: lifetime, isStory: isStory, recipientID: friend.id)
                    await messenger.send(payload, to: friend.card)
                }
                PixliTheme.haptic(); onSent()
            } catch { self.error = error.localizedDescription }
            sending = false
        }
    }
}
