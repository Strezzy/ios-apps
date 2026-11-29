import SwiftUI
import UIKit

struct DriftView: View {
    @Bindable var model: DriftModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.scenePhase) private var scenePhase

    @State private var transitionProgress = 1.0
    @State private var saveProgress = 1.0
    @State private var isTransitioning = false
    @State private var isSaveAnimating = false
    @State private var showOptions = false
    @State private var showLink = false
    @State private var pendingLink = false
    @State private var link = ""
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var thermalState = ProcessInfo.processInfo.thermalState

    private var effects: Bool {
        model.effectsEnabled && !reduceMotion && !lowPower &&
            thermalState != .serious && thermalState != .critical && model.isActive
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                if let photo = model.current {
                    DriftPhotoStage(photo: photo, previous: model.previous,
                                    transitionProgress: transitionProgress, saveProgress: saveProgress,
                                    effects: effects, reduceMotion: reduceMotion,
                                    reduceTransparency: reduceTransparency || lowPower,
                                    isActive: model.isActive && !lowPower && thermalState != .serious && thermalState != .critical,
                                    isTransitioning: isTransitioning, isSaveAnimating: isSaveAnimating,
                                    canGoBack: model.canGoBack,
                                    onNext: model.next, onBack: model.back)
                        .ignoresSafeArea()
                } else {
                    emptyState
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.bottom, 72)
                }
                VStack(spacing: 0) {
                    topControls(availableSize: geometry.size)
                        .padding(.horizontal, 8)
                        .padding(.top, 6)
                    if let notice = model.notice {
                        noticeView(notice)
                            .padding(.horizontal, 20)
                            .padding(.top, 8)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    Spacer(minLength: 12)
                    if model.isLoading && model.current != nil {
                        Text("Finding another image")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.82))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(.black.opacity(0.45), in: Capsule())
                            .padding(.bottom, 14)
                            .accessibilityIdentifier("drift.loading")
                            .transition(.opacity)
                    }
                    controls
                        .padding(.bottom, geometry.size.width > geometry.size.height ? 10 : 18)
                }
                .padding(.horizontal, 12)
            }
        }
        .preferredColorScheme(.dark)
        .tint(.white)
        .statusBarHidden(model.current != nil)
        .persistentSystemOverlays(.hidden)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: model.notice?.id)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.isLoading)
        .task { model.start() }
        .onChange(of: scenePhase) { _, phase in model.setActive(phase == .active) }
        .onChange(of: model.transitionID) { _, id in animateTransition(id: id) }
        .onChange(of: model.saveID) { _, _ in animateSave() }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            thermalState = ProcessInfo.processInfo.thermalState
        }
        .onChange(of: showOptions) { _, presented in
            if !presented && pendingLink {
                pendingLink = false
                // Present the text field after the options sheet finishes dismissing.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    showLink = true
                }
            }
        }
        .alert("Open image link", isPresented: $showLink) {
            TextField("https://…", text: $link)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("drift.linkField")
            Button("Cancel", role: .cancel) { link = "" }
            Button("Open") {
                let value = link.trimmingCharacters(in: .whitespacesAndNewlines)
                if let url = URL(string: value) { model.open(url: url) }
                link = ""
            }
            .disabled(URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)) == nil)
        } message: {
            Text("Paste an image or viewer link from one of your image sources.")
        }
    }

    private func topControls(availableSize: CGSize) -> some View {
        HStack(spacing: 16) {
            if let photo = model.current {
                DriftHostBadge(host: photo.host, reduceTransparency: reduceTransparency)
                    .frame(maxWidth: 200, alignment: .leading)
            }
            Spacer(minLength: 12)
            Button { showOptions = true } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 16, weight: .medium))
            }
            .buttonStyle(DriftControlStyle(diameter: 36, prominent: false,
                                          reduceTransparency: reduceTransparency,
                                          reduceMotion: reduceMotion))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel("Image sources and settings")
            .accessibilityHint("Choose which websites can provide random images.")
            .accessibilityIdentifier("drift.settings")
            .popover(isPresented: $showOptions, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                DriftPreferencesSheet(model: model) {
                    pendingLink = true
                    showOptions = false
                }
                .frame(width: min(340, max(260, availableSize.width - 32)),
                       height: min(560, max(240, availableSize.height - 28)))
                .presentationCompactAdaptation(.popover)
            }
        }
        .frame(minHeight: 44)
    }

    private var controls: some View {
        GlassEffectContainer(spacing: 18) {
            HStack(alignment: .center, spacing: 18) {
                Button(action: model.save) {
                    Group {
                        if model.isSaving {
                            ProgressView().tint(.white).controlSize(.small)
                        } else {
                            Image(systemName: model.hasSavedCurrent ? "checkmark" : "arrow.down.to.line")
                                .font(.system(size: 20, weight: .medium))
                                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                                .foregroundStyle(model.hasSavedCurrent ? Color(red: 0.61, green: 0.95, blue: 0.86) : .white)
                        }
                    }
                }
                .buttonStyle(DriftControlStyle(diameter: 54, prominent: false,
                                              reduceTransparency: reduceTransparency,
                                              reduceMotion: reduceMotion))
                .disabled(model.current == nil || model.isSaving || model.hasSavedCurrent)
                .opacity(model.current == nil ? 0.42 : 1)
                .accessibilityLabel("Save image")
                .accessibilityValue(model.hasSavedCurrent ? "Saved" : model.isSaving ? "Saving" : "Not saved")
                .accessibilityHint("Saves the original image at its full available resolution to Photos.")
                .accessibilityIdentifier("drift.save")

                Button(action: model.next) {
                    Group {
                        if model.isLoading {
                            ProgressView().tint(.white).controlSize(.regular)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 27, weight: .medium))
                        }
                    }
                }
                .buttonStyle(DriftControlStyle(diameter: 72, prominent: true,
                                              reduceTransparency: reduceTransparency,
                                              reduceMotion: reduceMotion))
                .accessibilityLabel("Next image")
                .accessibilityValue(model.isLoading ? "Loading" : "Ready")
                .accessibilityHint("Finds a random image. Touch and hold for options.")
                .accessibilityIdentifier("drift.refresh")
                .accessibilityAction(named: Text("Options")) { showOptions = true }
                .contextMenu {
                    if model.canGoBack {
                        Button("Previous image", systemImage: "arrow.left", action: model.back)
                            .accessibilityIdentifier("drift.previous")
                    }
                    Button("Open image link", systemImage: "link") { showLink = true }
                        .accessibilityIdentifier("drift.openLink")
                    Button("Options", systemImage: "slider.horizontal.3") { showOptions = true }
                        .accessibilityIdentifier("drift.options")
                }
            }
        }
        .padding(.horizontal, 24)
        .background {
            Ellipse().fill(.black.opacity(0.32))
                .frame(width: 220, height: 90)
                .blur(radius: 26)
                .allowsHitTesting(false)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(Color(red: 0.30, green: 0.70, blue: 0.68).opacity(0.10))
                    .frame(width: 116, height: 116)
                    .blur(radius: 25)
                Circle().strokeBorder(.white.opacity(0.10), lineWidth: 1)
                    .frame(width: 64, height: 64)
                if model.isLoading {
                    ProgressView().tint(.white.opacity(0.85))
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
            .frame(width: 116, height: 90)
            Text(model.isLoading ? "Finding an image" : "Ready when you are")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.86))
            if !model.isLoading {
                Text("Tap refresh to begin.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.42))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("drift.empty")
    }

    @ViewBuilder
    private func noticeView(_ notice: DriftNotice) -> some View {
        let symbol: String = {
            switch notice.kind {
            case .saved: return "checkmark.circle.fill"
            case .error: return "exclamationmark.circle"
            case .info: return "info.circle"
            }
        }()
        let isError: Bool = {
            if case .error = notice.kind { return true }
            return false
        }()
        DriftNoticeCard(title: notice.title, message: notice.message, symbol: symbol,
                        isError: isError, reduceTransparency: reduceTransparency,
                        dismiss: model.dismissNotice,
                        openSettings: notice.opensSettings ? {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } : nil)
            .task(id: notice.id) {
                guard !isError else { return }
                do { try await Task.sleep(for: .seconds(3.4)) } catch { return }
                if model.notice?.id == notice.id { model.dismissNotice() }
            }
    }

    private func animateTransition(id: Int) {
        if model.hapticsEnabled && model.isActive {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.55)
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            transitionProgress = 0
            isTransitioning = true
        }
        let duration = reduceMotion ? 0.12 : effects ? 0.58 : 0.24
        Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            guard model.transitionID == id else { return }
            withAnimation(.easeInOut(duration: duration)) { transitionProgress = 1 }
            do { try await Task.sleep(for: .seconds(duration + 0.04)) } catch { return }
            if model.transitionID == id {
                isTransitioning = false
                model.finishTransition()
            }
        }
    }

    private func animateSave() {
        if model.hapticsEnabled && model.isActive {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        guard effects else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            saveProgress = 0
            isSaveAnimating = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(16))
            withAnimation(.linear(duration: 0.65)) { saveProgress = 1 }
            try? await Task.sleep(for: .milliseconds(680))
            isSaveAnimating = false
        }
    }
}
