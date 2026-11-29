import Foundation
import Observation
import UIKit

struct DriftNotice: Identifiable, Equatable {
    enum Kind: Equatable { case info, error, saved }
    let id = UUID()
    let title: String
    let message: String
    let kind: Kind
    var opensSettings = false
}

@MainActor
@Observable
final class DriftModel {
    private(set) var current: DriftPhoto?
    private(set) var previous: DriftPhoto?
    private(set) var isLoading = false
    private(set) var isSaving = false
    private(set) var isActive = true
    private(set) var notice: DriftNotice?
    private(set) var transitionID = 0
    private(set) var saveID = 0
    private(set) var enabledHosts: Set<ImageHost>

    var effectsEnabled: Bool {
        didSet { preferences?.set(effectsEnabled, forKey: "drift.effects") }
    }
    var hapticsEnabled: Bool {
        didSet { preferences?.set(hapticsEnabled, forKey: "drift.haptics") }
    }

    var canGoBack: Bool { historyIndex > 0 }
    var hasSavedCurrent: Bool { current.map { savedIDs.contains($0.id) } ?? false }

    @ObservationIgnored private let source: any PhotoSource
    @ObservationIgnored private let photoWriter: any PhotoWriting
    @ObservationIgnored private let preferences: UserDefaults?
    @ObservationIgnored private let preloadingEnabled: Bool
    private var history: [DriftPhoto] = []
    private var historyIndex = -1
    private var savedIDs = Set<String>()
    @ObservationIgnored private var prefetched: DriftPhoto?
    @ObservationIgnored private var savingPhoto: DriftPhoto?
    @ObservationIgnored private var retired: [URL: DriftPhoto] = [:]
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var loadToken: UUID?
    @ObservationIgnored private var waitingForNext = false
    @ObservationIgnored private var savingTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false

    init(source: any PhotoSource = MultiHostPhotoSource(),
         photoWriter: any PhotoWriting = PhotoLibraryWriter(),
         preferences: UserDefaults? = .standard,
         preloadingEnabled: Bool = true) {
        self.source = source
        self.photoWriter = photoWriter
        self.preferences = preferences
        self.preloadingEnabled = preloadingEnabled
        let storedHosts = Set((preferences?.stringArray(forKey: "drift.sources") ?? [ImageHost.imgur.rawValue])
            .compactMap(ImageHost.init(rawValue:)))
        enabledHosts = storedHosts.isEmpty ? [.imgur] : storedHosts
        effectsEnabled = preferences?.object(forKey: "drift.effects") as? Bool ?? true
        hapticsEnabled = preferences?.object(forKey: "drift.haptics") as? Bool ?? true
    }

    static func production() -> DriftModel {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        let isUITest = arguments.contains("-drift-ui-testing")
        let isOfflineTest = arguments.contains("-drift-ui-offline")
        let isHostedTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if isUITest || isOfflineTest || isHostedTest {
            let suite = "com.strezzy.drift.ui-tests"
            let testPreferences = (isUITest || isOfflineTest) ? UserDefaults(suiteName: suite) : nil
            if arguments.contains("-drift-reset-preferences") {
                testPreferences?.removePersistentDomain(forName: suite)
            }
            let result = DriftModel(
                source: FixturePhotoSource(failFirst: isOfflineTest),
                photoWriter: FixturePhotoWriter(),
                preferences: testPreferences,
                preloadingEnabled: false
            )
            if arguments.contains("-drift-reduce-effects") { result.effectsEnabled = false }
            return result
        }
        #endif
        return DriftModel()
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        next()
    }

    func isHostEnabled(_ host: ImageHost) -> Bool { enabledHosts.contains(host) }

    func setHost(_ host: ImageHost, enabled: Bool) {
        var selection = enabledHosts
        if enabled { selection.insert(host) } else { selection.remove(host) }
        guard !selection.isEmpty, selection != enabledHosts else { return }
        enabledHosts = selection
        preferences?.set(selection.map(\.rawValue).sorted(), forKey: "drift.sources")
        // Never show an old preload after the user changes the source mix.
        // The displayed original remains available for viewing and saving.
        cancelLoad()
        discardPrefetch()
        if current == nil, hasStarted, isActive { next() }
        else { schedulePrefetch() }
    }

    func next() {
        guard isActive, !isLoading else { return }
        dismissNotice()
        let forward = history.indices.first { $0 > historyIndex && enabledHosts.contains(history[$0].host) }
        if let forward {
            historyIndex = forward
            present(history[historyIndex])
            schedulePrefetch()
        } else if let photo = prefetched {
            prefetched = nil
            appendAndPresent(photo)
            schedulePrefetch()
        } else if loadTask != nil {
            // Promote the one in-flight preload; tapping never starts parallel scans.
            waitingForNext = true
            isLoading = true
        } else {
            beginLoad(isPrefetch: false)
        }
    }

    func back() {
        guard canGoBack else { return }
        dismissNotice()
        if isLoading { cancelLoad() }
        historyIndex -= 1
        present(history[historyIndex])
    }

    func open(url: URL) {
        guard isActive else { return }
        cancelLoad()
        discardPrefetch()
        dismissNotice()
        beginLoad(url: url, isPrefetch: false)
    }

    func save() {
        guard let photo = current, !isSaving else { return }
        guard !savedIDs.contains(photo.id) else {
            show(DriftNotice(title: "Already saved", message: "This image is in Photos.", kind: .info))
            return
        }
        isSaving = true
        savingPhoto = photo
        let writer = photoWriter
        savingTask = Task { [weak self] in
            do {
                try await writer.save(photo)
                guard let self else { return }
                self.savedIDs.insert(photo.id)
                // Only animate the displayed photo if it is the one that was saved.
                if self.current?.id == photo.id { self.saveID += 1 }
                self.show(DriftNotice(title: "Saved to Photos", message: photo.dimensionsText, kind: .saved))
            } catch {
                guard let self else { return }
                if let error = error as? PhotoLibraryError, error == .permissionDenied {
                    self.show(DriftNotice(title: "Allow saving in Settings",
                                          message: error.localizedDescription, kind: .error, opensSettings: true))
                } else {
                    self.show(DriftNotice(title: "Couldn't save image",
                                          message: error.localizedDescription, kind: .error))
                }
            }
            guard let self else { return }
            self.isSaving = false
            self.savingPhoto = nil
            self.savingTask = nil
            self.cleanRetiredPhotos()
        }
    }

    func finishTransition() {
        previous = nil
        cleanRetiredPhotos()
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if !active {
            cancelLoad()
            previous = nil
            cleanRetiredPhotos()
        } else if current == nil {
            next()
        } else {
            schedulePrefetch()
        }
    }

    func clearTemporaryImages() {
        cancelLoad()
        discardPrefetch()
        let oldHistory = history
        history = current.map { [$0] } ?? []
        historyIndex = history.isEmpty ? -1 : 0
        previous = nil
        oldHistory.forEach(retire)
        cleanRetiredPhotos()
        show(DriftNotice(title: "Temporary images cleared",
                         message: "The current photo is still available.", kind: .info))
    }

    func trimMemory() {
        cancelLoad()
        discardPrefetch()
        let oldHistory = history
        history = current.map { [$0] } ?? []
        historyIndex = history.isEmpty ? -1 : 0
        previous = nil
        oldHistory.forEach(retire)
        cleanRetiredPhotos()
    }

    func dismissNotice() {
        noticeTask?.cancel()
        noticeTask = nil
        notice = nil
    }

    private func beginLoad(url: URL? = nil, isPrefetch: Bool) {
        guard loadTask == nil, isActive else { return }
        let token = UUID()
        loadToken = token
        waitingForNext = !isPrefetch
        isLoading = !isPrefetch
        let excluded = Set(history.map(\.id)).union(retired.values.map(\.id))
        let source = self.source
        let enabledHosts = self.enabledHosts
        loadTask = Task { [weak self] in
            do {
                if isPrefetch { try await Task.sleep(for: .milliseconds(800)) }
                let photo: DriftPhoto
                if let url { photo = try await source.photo(at: url) }
                else { photo = try await source.next(excluding: excluded, enabledHosts: enabledHosts) }
                guard let self, self.loadToken == token, !Task.isCancelled, self.isActive else {
                    await source.removeCachedPhoto(photo)
                    return
                }
                let shouldPresent = self.waitingForNext
                self.loadTask = nil
                self.loadToken = nil
                self.waitingForNext = false
                self.isLoading = false
                if shouldPresent {
                    self.appendAndPresent(photo)
                    self.schedulePrefetch()
                } else {
                    self.prefetched = photo
                }
            } catch {
                guard let self, self.loadToken == token else { return }
                let shouldShow = self.waitingForNext
                self.loadTask = nil
                self.loadToken = nil
                self.waitingForNext = false
                self.isLoading = false
                if shouldShow, !(error is CancellationError), !Task.isCancelled {
                    self.show(self.notice(for: error))
                }
            }
        }
    }

    private func schedulePrefetch() {
        guard preloadingEnabled, isActive, current != nil, prefetched == nil,
              loadTask == nil, historyIndex == history.count - 1,
              !ProcessInfo.processInfo.isLowPowerModeEnabled,
              ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return }
        beginLoad(isPrefetch: true)
    }

    private func cancelLoad() {
        loadToken = nil
        loadTask?.cancel()
        loadTask = nil
        waitingForNext = false
        isLoading = false
    }

    private func appendAndPresent(_ photo: DriftPhoto) {
        if let existingIndex = history.firstIndex(where: { $0.id == photo.id }) {
            // A pasted URL may revisit a known item. Keep only one history entry.
            let original = history[existingIndex]
            if original.fileURL != photo.fileURL { retire(original) }
            history[existingIndex] = photo
            historyIndex = existingIndex
        } else {
            if historyIndex + 1 < history.count {
                let removed = Array(history[(historyIndex + 1)...])
                history.removeSubrange((historyIndex + 1)...)
                removed.forEach(retire)
            }
            history.append(photo)
            if history.count > 8 { retire(history.removeFirst()) }
            historyIndex = history.count - 1
        }
        present(photo)
    }

    private func present(_ photo: DriftPhoto) {
        if let previous { retire(previous) }
        previous = current
        current = photo
        transitionID += 1
        cleanRetiredPhotos()
    }

    private func discardPrefetch() {
        if let prefetched { retire(prefetched) }
        prefetched = nil
        cleanRetiredPhotos()
    }

    private func retire(_ photo: DriftPhoto) {
        retired[photo.fileURL] = photo
    }

    private func cleanRetiredPhotos() {
        var retained = Set(history.map(\.fileURL))
        [current, previous, prefetched, savingPhoto].compactMap { $0 }.forEach { retained.insert($0.fileURL) }
        let removable = retired.filter { !retained.contains($0.key) }
        for (url, photo) in removable {
            retired.removeValue(forKey: url)
            let source = self.source
            Task { await source.removeCachedPhoto(photo) }
        }
    }

    private func show(_ value: DriftNotice) {
        dismissNotice()
        notice = value
        guard value.kind != .error else { return }
        noticeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            guard self?.notice?.id == value.id else { return }
            self?.notice = nil
            self?.noticeTask = nil
        }
    }

    private func notice(for error: Error) -> DriftNotice {
        guard let error = error as? PhotoSourceError else {
            return DriftNotice(title: "Couldn't load an image", message: "Tap refresh to try again.", kind: .error)
        }
        switch error {
        case .offline:
            return DriftNotice(title: "You're offline", message: "Connect to the internet, then tap refresh.", kind: .error)
        case .rateLimited(let until):
            let remaining = until.timeIntervalSinceNow
            guard remaining.isFinite, remaining <= 86_400 else {
                return DriftNotice(title: "Sources need a pause", message: "Try again later.", kind: .error)
            }
            let seconds = max(1, Int(ceil(max(0, remaining))))
            let wait = seconds < 60 ? "\(seconds) seconds" : "\(Int(ceil(Double(seconds) / 60))) minutes"
            return DriftNotice(title: "Sources need a pause", message: "Try again in \(wait).", kind: .error)
        case .accessRestricted:
            return DriftNotice(title: "Source unavailable", message: "Try another source in the top settings menu.", kind: .error)
        case .invalidURL:
            return DriftNotice(title: "Check the image link", message: "Paste an image or viewer link from a supported source.", kind: .error)
        case .imageTooLarge:
            return DriftNotice(title: "This image is too large", message: "Tap refresh for another image.", kind: .error)
        case .unsupportedImage:
            return DriftNotice(title: "Can't open this image", message: "Try another image link or tap refresh.", kind: .error)
        case .serverUnavailable, .invalidResponse:
            return DriftNotice(title: "Sources aren't responding", message: "Your current image is still available. Try again in a moment.", kind: .error)
        case .storageUnavailable:
            return DriftNotice(title: "Not enough storage", message: "Free some space on your iPhone, then try again.", kind: .error)
        case .unavailable:
            return DriftNotice(title: "Still looking", message: "Try again, or enable another source in settings.", kind: .error)
        }
    }
}
