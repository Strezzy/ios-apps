import SwiftUI

@main
struct PixliApp: App {
    private let boot: Result<PixelStore, Error>
    init() {
        do {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Pixli-UITests-\(UUID().uuidString)")
                let store = try PixelStore(directory: directory, vault: IdentityVault(inMemory: true))
                try PreviewFixtures.prepare(store)
                boot = .success(store)
            } else { boot = .success(try PixelStore()) }
            #else
            boot = .success(try PixelStore())
            #endif
        } catch { boot = .failure(error) }
    }

    var body: some Scene {
        WindowGroup {
            switch boot {
            case .success(let store): PixliSession(store: store).tint(PixliTheme.cyan)
            case .failure(let error):
                ZStack {
                    PixliBackground()
                    ContentUnavailableView("Pixli couldn't open", systemImage: "key.slash",
                        description: Text("Your existing data has not been replaced. Unlock your iPhone and reopen Pixli.\n\n\(error.localizedDescription)"))
                }
            }
        }
    }
}

struct PixliSession: View {
    @StateObject private var store: PixelStore
    @StateObject private var messenger: Messenger
    init(store: PixelStore) {
        _store = StateObject(wrappedValue: store)
        _messenger = StateObject(wrappedValue: Messenger(store: store))
    }
    var body: some View {
        PixliRootView().environmentObject(store).environmentObject(messenger)
    }
}

enum PixliPage: Int, CaseIterable {
    case stories, camera, chats
    var title: String { switch self { case .stories: "Stories"; case .camera: "Camera"; case .chats: "Chats" } }
    var symbol: String { switch self { case .stories: "circle.dashed"; case .camera: "camera"; case .chats: "bubble.left.and.bubble.right" } }
    var selectedSymbol: String {
        switch self { case .stories: "circle.inset.filled"; case .camera: "camera.fill"; case .chats: "bubble.left.and.bubble.right.fill" }
    }
}

struct PixliRootView: View {
    @EnvironmentObject private var store: PixelStore
    @EnvironmentObject private var messenger: Messenger
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var camera = CameraController()
    @State private var page = PixliPage.camera
    @State private var showSettings = false
    @State private var showFriends = false
    @State private var viewedPixel: StoredPixel?
    @State private var viewedStory: StorySelection?
    @State private var conversationOpen = false
    @State private var shutterPressed = false
    @State private var captureRecipientID: String?
    @State private var captureAsStory = false
    @State private var notice: PixliErrorNotice?

    private var viewingMedia: Bool { viewedPixel != nil || viewedStory != nil }
    private var hideTabs: Bool {
        viewingMedia || camera.captured != nil || (page == .chats && conversationOpen)
    }

    var body: some View {
        ZStack {
            if page == .camera { Color.black.ignoresSafeArea() }
            else { PixliBackground() }

            // A system tab bar owns the Liquid Glass material, movable touch
            // lens, hit testing, selection tint, and accessibility behavior.
            TabView(selection: $page) {
                Tab(value: PixliPage.stories) {
                    StoriesView(onOpen: { viewedStory = $0 },
                                onCamera: { openCamera(recipient: nil, story: true) },
                                onFriends: { showFriends = true })
                        .contentShape(Rectangle()).simultaneousGesture(pageSwipe)
                        .toolbar(hideTabs ? .hidden : .visible, for: .tabBar)
                } label: { tabLabel(.stories) }

                Tab(value: PixliPage.camera) {
                    cameraContent
                        .toolbar(hideTabs ? .hidden : .visible, for: .tabBar)
                        .toolbarColorScheme(.dark, for: .tabBar)
                } label: { tabLabel(.camera) }

                Tab(value: PixliPage.chats) {
                    ChatsView(onOpen: { viewedPixel = $0 }, onFriends: { showFriends = true },
                              onCamera: { openCamera(recipient: $0, story: false) },
                              onConversationChanged: { conversationOpen = $0 })
                        .contentShape(Rectangle()).simultaneousGesture(pageSwipe)
                        .toolbar(hideTabs ? .hidden : .visible, for: .tabBar)
                } label: { tabLabel(.chats) }
            }
            .tabViewStyle(.tabBarOnly)
            .tabBarMinimizeBehavior(.never)
            .tint(PixliTheme.cyan)
            .allowsHitTesting(!viewingMedia)
            .accessibilityHidden(viewingMedia)

            if let pixel = viewedPixel {
                PixelViewer(pixel: pixel, onClose: { viewedPixel = nil })
                    .id(pixel.id).transition(.opacity).zIndex(2)
            }
            if let selection = viewedStory {
                StoryViewer(selection: selection, onClose: { viewedStory = nil })
                    .id(selection.id).transition(.opacity).zIndex(3)
            }
            if scenePhase != .active {
                ZStack {
                    PixliBackground()
                    Image("PixliMark").resizable().scaledToFit().frame(width: 82, height: 82)
                        .clipShape(RoundedRectangle(cornerRadius: 25))
                }.ignoresSafeArea().transition(.identity).zIndex(10)
            }
        }
        .preferredColorScheme(page == .camera || viewingMedia ? .dark : nil)
        .statusBarHidden(viewingMedia || camera.captured != nil)
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showFriends) { FriendsView() }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: viewingMedia)
        .onAppear { updateCamera(); messenger.setForeground(scenePhase == .active) }
        .onChange(of: page) { _, next in
            PixliTheme.haptic()
            if next != .camera { captureRecipientID = nil; captureAsStory = false }
            updateCamera()
        }
        .onChange(of: scenePhase) { _, phase in
            messenger.setForeground(phase == .active)
            updateCamera()
            if phase == .active {
                do { try store.purgeExpired() } catch { notice = .init(message: error.localizedDescription) }
            }
        }
        .onChange(of: camera.captured?.id) { _, _ in updateCamera() }
        .onChange(of: showFriends) { _, _ in updateCamera() }
        .onChange(of: showSettings) { _, _ in updateCamera() }
        .onChange(of: viewedPixel?.id) { _, _ in updateCamera() }
        .onChange(of: viewedStory?.id) { _, _ in updateCamera() }
        .onChange(of: messenger.error) { _, error in if let error { notice = .init(message: error) } }
        .onChange(of: store.lastError) { _, error in if let error { notice = .init(message: error) } }
        .alert(item: $notice) { error in
            Alert(title: Text("Pixli update"), message: Text(error.message), dismissButton: .default(Text("OK")))
        }
    }

    @ViewBuilder private var cameraContent: some View {
        ZStack {
            if let media = camera.captured {
                PixelComposer(media: media, initialRecipientID: captureRecipientID, initialStory: captureAsStory,
                    onDiscard: { camera.captured = nil },
                    onSent: { isStory in
                        camera.captured = nil
                        captureRecipientID = nil; captureAsStory = false
                        go(isStory ? .stories : .chats)
                    })
                    .id(media.id).transition(.opacity)
            } else {
                CameraPage(camera: camera, onSettings: { showSettings = true },
                           onFriends: { showFriends = true },
                           onShutterInteraction: { shutterPressed = $0 })
                    .contentShape(Rectangle()).simultaneousGesture(pageSwipe)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: camera.captured?.id)
    }

    private func tabLabel(_ item: PixliPage) -> some View {
        Label(item.title, systemImage: page == item ? item.selectedSymbol : item.symbol)
            .accessibilityIdentifier("pixli.tab.\(item.title.lowercased())")
    }

    private var pageSwipe: some Gesture {
        DragGesture(minimumDistance: 36).onEnded { value in
            guard camera.captured == nil, !viewingMedia, !shutterPressed,
                  !camera.isRecordingBusy, !camera.isCapturing,
                  !(page == .chats && conversationOpen),
                  abs(value.translation.width) > 70,
                  abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
            let offset = value.translation.width < 0 ? 1 : -1
            if let next = PixliPage(rawValue: page.rawValue + offset) { go(next) }
        }
    }

    private func openCamera(recipient: String?, story: Bool) {
        captureRecipientID = recipient; captureAsStory = story
        go(.camera)
    }
    private func go(_ next: PixliPage) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { page = next }
    }
    private func updateCamera() {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") { return }
        #endif
        if page == .camera && scenePhase == .active && camera.captured == nil &&
            !showSettings && !showFriends && !viewingMedia {
            camera.start()
        } else { camera.stop() }
    }
}
