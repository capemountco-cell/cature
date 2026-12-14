import SwiftUI
import CatureCore

/// The camera is the home screen. Everything else opens over it.
struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            CameraScreen()
        }
        .fullScreenCover(item: $model.destination) { destination in
            Group {
                switch destination {
                case .gallery: GalleryScreen()
                case .looks: LooksScreen()
                case .rolls: FilmRollsScreen()
                case .albums: SharedAlbumsScreen()
                case .settings: SettingsScreen()
                case .more: MoreScreen()
                }
            }
            .environmentObject(model)
            .environmentObject(model.settings)
            .environmentObject(model.darkroom)
            .environmentObject(model.camera)
            .environmentObject(model.backend)
            .preferredColorScheme(.dark)
        }
        .sheet(item: $model.incomingRecipe) { recipe in
            RecipeImportSheet(recipe: recipe)
                .environmentObject(model)
                .environmentObject(model.darkroom)
                .environmentObject(model.camera)
                .presentationDetents([.medium])
        }
        .fullScreenCover(isPresented: Binding(get: { !settings.hasOnboarded }, set: { _ in })) {
            OnboardingScreen().environmentObject(settings)
        }
        .toast($model.toast)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: if model.destination == nil && settings.hasOnboarded { model.camera.engine.start() }
            case .background: model.camera.engine.stop()
            default: break
            }
        }
        .onChange(of: model.destination) { _, destination in
            if destination == nil { model.camera.reloadRoll(); model.camera.engine.start() } else { model.camera.engine.stop() }
        }
        .onChange(of: settings.hasOnboarded) { _, done in if done { model.camera.engine.start() } }
    }
}
