import SwiftUI
import UIKit

@main
struct DriftApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = DriftModel.production()

    var body: some Scene {
        WindowGroup {
            DriftView(model: model)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { _, phase in
                    model.setActive(phase == .active)
                }
                .onReceive(NotificationCenter.default.publisher(
                    for: UIApplication.didReceiveMemoryWarningNotification
                )) { _ in
                    model.trimMemory()
                }
        }
    }
}
