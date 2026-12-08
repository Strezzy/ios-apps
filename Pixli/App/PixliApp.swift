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
    var symbol: String { switch self { case .stories: "circle.dashed.inset.filled"; case .camera: "camera.fill"; case .chats: "bubble.left.and.bubble.right" } }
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
    @State private var notice: PixliErrorNotice?

    var body: some View {
        ZStack(alignment: .bottom) {
            if page == .camera { Color.black.ignoresSafeArea() }
            else { PixliBackground() }
            TabView(selection: $page) {
                StoriesView(onOpen: { viewedPixel = $0 }, onCamera: { go(.camera) }, onFriends: { showFriends = true })
                    .tag(PixliPage.stories)
                CameraPage(camera: camera, onSettings: { showSettings = true }, onFriends: { showFriends = true })
                    .tag(PixliPage.camera)
                ChatsView(onOpen: { viewedPixel = $0 }, onFriends: { showFriends = true })
                    .tag(PixliPage.chats)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .accessibilityIdentifier("pixli.pages")
            navigation
                .padding(.horizontal, 55).padding(.bottom, 12)
        }
        .preferredColorScheme(page == .camera ? .dark : nil)
        .sheet(isPresented: $showSettings) { SettingsView() }
        .overlay {
            if scenePhase != .active {
                ZStack { PixliBackground(); Image("PixliMark").resizable().scaledToFit().frame(width: 82, height: 82).clipShape(RoundedRectangle(cornerRadius: 25)) }
                    .ignoresSafeArea().transition(.identity)
            }
        }
        .sheet(isPresented: $showFriends) { FriendsView() }
        .fullScreenCover(item: $camera.captured) { captured in
            PixelComposer(media: captured) { isStory in
                camera.captured = nil
                go(isStory ? .stories : .chats)
            }
        }
        .fullScreenCover(item: $viewedPixel) { pixel in PixelViewer(pixel: pixel) }
        .onAppear { updateCamera(); messenger.setForeground(true) }
        .onChange(of: page) { _, _ in PixliTheme.haptic(); updateCamera() }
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
        .onChange(of: messenger.error) { _, error in if let error { notice = .init(message: error) } }
        .onChange(of: store.lastError) { _, error in if let error { notice = .init(message: error) } }
        .alert(item: $notice) { error in Alert(title: Text("Connection update"), message: Text(error.message), dismissButton: .default(Text("OK"))) }
    }

    private var navigation: some View {
        HStack(spacing: 8) {
            ForEach(PixliPage.allCases, id: \.rawValue) { item in
                Button { go(item) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.symbol).font(.system(size: 19, weight: page == item ? .semibold : .regular))
                        Text(item.title).font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(page == item ? PixliTheme.cyan : (page == .camera ? Color.white.opacity(0.8) : .secondary))
                    .frame(maxWidth: .infinity).frame(height: 53)
                    .background(page == item ? PixliTheme.cyan.opacity(0.12) : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityIdentifier("pixli.tab.\(item.title.lowercased())")
                    .accessibilityAddTraits(page == item ? .isSelected : [])
            }
        }.padding(6).pixliGlass(in: Capsule(), interactive: true)
    }

    private func go(_ next: PixliPage) {
        withAnimation(reduceMotion ? .linear(duration: 0.1) : .spring(response: 0.42, dampingFraction: 0.88)) { page = next }
    }
    private func updateCamera() {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") { return }
        #endif
        if page == .camera && scenePhase == .active && camera.captured == nil && !showSettings && !showFriends && viewedPixel == nil {
            camera.start()
        } else { camera.stop() }
    }
}
