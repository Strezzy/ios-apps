import SwiftUI

struct DriftPreferencesSheet: View {
    @Bindable var model: DriftModel
    @Environment(\.dismiss) private var dismiss
    let openLink: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(ImageHost.allCases) { host in
                        Toggle(isOn: Binding(
                            get: { model.isHostEnabled(host) },
                            set: { model.setHost(host, enabled: $0) }
                        )) {
                            HStack(spacing: 10) {
                                DriftHostLogo(host: host, size: 22)
                                Text(host.displayName)
                                    .font(.subheadline)
                            }
                        }
                        .disabled(model.enabledHosts.count == 1 && model.isHostEnabled(host))
                        .accessibilityIdentifier("drift.source.\(host.rawValue)")
                    }
                } header: {
                    Text("Image sources")
                } footer: {
                    Text("Keep at least one source on. Refresh mixes your enabled sources and tries another when one is unavailable.")
                }
                Section {
                    Toggle("Motion effects", isOn: $model.effectsEnabled)
                        .accessibilityIdentifier("drift.effects")
                    Toggle("Haptics", isOn: $model.hapticsEnabled)
                        .accessibilityIdentifier("drift.haptics")
                } header: {
                    Text("Viewer")
                }
                Section {
                    Button("Open image link", systemImage: "link") {
                        dismiss()
                        openLink()
                    }
                    .accessibilityIdentifier("drift.openLink")
                    if let photo = model.current {
                        LabeledContent("Source", value: photo.host.displayName)
                        LabeledContent("Resolution", value: photo.dimensionsText)
                        LabeledContent("File size", value: ByteCountFormatter.string(
                            fromByteCount: photo.byteCount, countStyle: .file))
                        LabeledContent("Format", value: photo.filename.pathExtension.uppercased())
                    }
                } footer: {
                    Text("Save keeps the original file delivered by the image host, at its full available resolution.")
                }
                Section {
                    Button("Clear temporary images", systemImage: "trash") {
                        model.clearTemporaryImages()
                    }
                    .accessibilityIdentifier("drift.clearCache")
                } footer: {
                    Text("Photos you save to your library stay there.")
                }
                Section {
                    Text("No account, ads or analytics. Your enabled image hosts receive the requests needed to load images.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("About")
                }
            }
            .accessibilityIdentifier("drift.preferencesForm")
            .navigationTitle("Sources & settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("drift.done")
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(.white)
    }
}

private extension String {
    var pathExtension: String { (self as NSString).pathExtension }
}
