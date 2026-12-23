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
            MoreSheet()
            // The library covers the whole screen over the live camera: no shrunken card behind it,
            // no half-open stop. One swipe down closes it.
            if model.destination == .gallery {
                GalleryScreen(onClose: closeLibrary)
                    .environmentObject(model)
                    .environmentObject(model.settings)
                    .environmentObject(model.darkroom)
                    .environmentObject(model.camera)
                    .environmentObject(model.backend)
                    .preferredColorScheme(.dark)
                    .transition(.move(edge: .bottom))
                    .zIndex(1)
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.9), value: model.destination == .gallery)
        .fullScreenCover(item: coverDestination) { destination in
            Group {
                switch destination {
                case .gallery: EmptyView()
                case .looks: LooksScreen()
                case .rolls: FilmRollsScreen()
                case .albums: SharedAlbumsScreen()
                case .settings: SettingsScreen()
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
            case .active:
                if model.destination == nil && settings.hasOnboarded { model.camera.engine.start() }
                model.macLink.syncSoon()
            case .background:
                model.camera.engine.stop()
                model.macLink.appDidEnterBackground()
            default: break
            }
        }
        .onChange(of: model.destination) { _, destination in
            // The camera stays live behind the library.
            if destination == nil || destination == .gallery {
                model.camera.reloadRoll()
                model.camera.engine.start()
            } else {
                model.camera.engine.stop()
            }
        }
        .onChange(of: settings.hasOnboarded) { _, done in if done { model.camera.engine.start() } }
    }

    private func closeLibrary() {
        if model.destination == .gallery { model.destination = nil }
    }

    private var coverDestination: Binding<AppDestination?> {
        Binding(
            get: { model.destination == .gallery ? nil : model.destination },
            set: { next in
                if next == nil && model.destination == .gallery { return }
                model.destination = next
            }
        )
    }
}
