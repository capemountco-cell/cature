import SwiftUI
import SwiftData
import CatureCore

/// Full-screen destinations reachable from the camera.
enum AppDestination: String, Identifiable {
    case gallery, looks, rolls, albums, settings
    var id: String { rawValue }
}

/// Composition root: owns the stores and services and routes deep links.
@MainActor
final class AppModel: ObservableObject {
    let container: ModelContainer
    let settings: AppSettings
    let darkroom: Darkroom
    let camera: CameraModel
    let backend: Backend
    /// The paired Mac's Silver folder, if any.
    let macLink: MacLink

    @Published var destination: AppDestination?
    /// The small More sheet over the camera.
    @Published var showMore = false
    /// The pose picker, over the running camera.
    @Published var showPoses = false
    /// A recipe received through a link, QR code or file, waiting for the user to accept it.
    @Published var incomingRecipe: Recipe?
    @Published var toast: String?

    static let isUITesting = ProcessInfo.processInfo.arguments.contains("-uiTesting")

    init() {
        container = CatureSchema.makeContainer(inMemory: AppModel.isUITesting)
        settings = AppModel.isUITesting ? AppSettings(defaults: UserDefaults(suiteName: "cature.uitests") ?? .standard) : .shared
        darkroom = Darkroom(container: container)
        camera = CameraModel(settings: settings, darkroom: darkroom)
        backend = Backend(darkroom: darkroom, settings: settings)
        macLink = MacLink(darkroom: darkroom, settings: settings)
        camera.onPhotoSaved = { [weak self] photo in
            self?.backend.photoCaptured(photo)
            self?.macLink.syncSoon(after: 8)
        }
        if AppModel.isUITesting { settings.hasOnboarded = true }
        darkroom.rebuildMissingRenders()
    }

    /// Handles `cature://join?t=…`, `cature://recipe?…` and opened `.caturerecipe` files.
    func open(_ url: URL) {
        if url.isFileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { toast = "That file couldn't be opened."; return }
            do { incomingRecipe = try RecipeCodec.decode(data) } catch { toast = error.localizedDescription }
            return
        }
        guard url.scheme?.lowercased() == InviteLink.scheme else { return }
        // The Lock Screen widget: straight to the camera, whatever was open before.
        if url.host?.lowercased() == "camera" { destination = nil; return }
        // Scanned from Silver for Mac's pairing code: this iPhone may now send photographs to that Mac.
        if url.host?.lowercased() == "pair-mac" {
            guard let pairing = MacSync.Pairing(url: url) else { toast = "That pairing code isn't complete. Show it again on the Mac."; return }
            macLink.pair(pairing)
            toast = "Paired with \(pairing.macName). Photographs go to its Silver folder while Silver is open on the same network."
            return
        }
        if let token = InviteLink.token(from: url) {
            backend.pendingJoinToken = token
            destination = .albums
        } else if url.host?.lowercased() == RecipeCodec.linkHost {
            if let code = RecipeShareLink.code(from: url) {
                openSharedRecipe(code: code)
            } else {
                // The whole recipe is inside the link: works offline and without an account.
                do { incomingRecipe = try RecipeCodec.recipe(from: url) } catch { toast = error.localizedDescription }
            }
        }
    }

    /// A short recipe link: the recipe is fetched from the server, then offered for import like any other.
    private func openSharedRecipe(code: String) {
        guard backend.isConfigured else { toast = "This build of Silver can't open shared recipe links."; return }
        guard backend.isSignedIn else {
            toast = "Sign in (Settings → Account) to open this shared recipe link."
            return
        }
        Task {
            do { incomingRecipe = try await backend.fetchSharedRecipe(code: code) }
            catch { toast = BackendErrorText.describe(error) }
        }
    }

    /// Text scanned from a QR code: an invitation, a recipe link, or nothing we understand.
    func handleScanned(_ text: String) -> Bool {
        if let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.lowercased() == InviteLink.scheme {
            open(url); return true
        }
        return false
    }
}
