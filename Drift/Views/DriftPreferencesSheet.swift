import SwiftUI

struct DriftPreferencesSheet: View {
    @Bindable var model: DriftModel
    @Environment(\.dismiss) private var dismiss
    let openLink: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Motion effects", isOn: $model.effectsEnabled)
                        .accessibilityIdentifier("drift.effects")
                    Toggle("Haptics", isOn: $model.hapticsEnabled)
                        .accessibilityIdentifier("drift.haptics")
                }
                Section {
                    Button("Open image link", systemImage: "link") {
                        dismiss()
                        openLink()
                    }
                    .accessibilityIdentifier("drift.openLink")
                    if let photo = model.current {
                        LabeledContent("Resolution", value: photo.dimensionsText)
                        LabeledContent("File size", value: ByteCountFormatter.string(
                            fromByteCount: photo.byteCount, countStyle: .file))
                        LabeledContent("Format", value: photo.filename.pathExtension.uppercased())
                    }
                } footer: {
                    Text("Save keeps the original file delivered by Imgur, at its full available resolution.")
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
                    Text("One image at a time.")
                        .font(.body.weight(.medium))
                    Text("Random direct Imgur links. No account, ads or analytics. Imgur receives the requests needed to load images.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Images are unfiltered and may contain mature or unexpected content. Availability and loading time depend on Imgur.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("About")
                }
            }
            .navigationTitle("Drift")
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
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

private extension String {
    var pathExtension: String { (self as NSString).pathExtension }
}
