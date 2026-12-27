import AppIntents

/// Lists Silver in the Shortcuts app and in the Action button's shortcut picker, with no setup.
struct SilverShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenSilverCameraIntent(),
            phrases: [
                "Open \(.applicationName) camera",
                "Take a photograph with \(.applicationName)",
            ],
            shortTitle: "Open Camera",
            systemImageName: "camera.aperture"
        )
    }
}
