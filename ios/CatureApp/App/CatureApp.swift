import SwiftUI
import SwiftData

@main
struct CatureApp: App {
    /// Receives the wake-up when background album uploads finish while the app isn't running.
    @UIApplicationDelegateAdaptor(CatureAppDelegate.self) private var appDelegate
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
                .onReceive(NotificationCenter.default.publisher(for: .silverOpenCamera)) { _ in model.destination = nil }
        }
    }
}
