import SwiftUI
import SwiftData

@main
struct CatureApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.settings)
                .environmentObject(model.darkroom)
                .environmentObject(model.camera)
                .environmentObject(model.backend)
                .modelContainer(model.container)
                .preferredColorScheme(.dark)
                .tint(Theme.champagne)
                .onOpenURL { model.open($0) }
        }
    }
}
