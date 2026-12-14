import AppIntents
import Foundation

extension Notification.Name {
    /// Posted when Silver is opened from the Lock Screen, Control Centre, the Action button or Shortcuts.
    static let silverOpenCamera = Notification.Name("SilverOpenCamera")
}

/// Opens Silver straight on the camera. It backs the Lock Screen control and also appears in
/// Shortcuts, so it can be given to the Action button.
struct OpenSilverCameraIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Silver Camera"
    static var description = IntentDescription("Opens Silver ready to take a photograph.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .silverOpenCamera, object: nil)
        return .result()
    }
}
