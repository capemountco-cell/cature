import AppIntents
import SwiftUI
import WidgetKit

/// Ways into the camera from outside the app: a Lock Screen widget (iOS 17) and a control for
/// the Lock Screen corners, Control Centre and the Action button (iOS 18).
@main
struct SilverWidgetBundle: WidgetBundle {
    var body: some Widget {
        LockScreenLauncher()
        if #available(iOSApplicationExtension 18.0, *) {
            CameraControl()
        }
    }
}

struct LauncherEntry: TimelineEntry {
    let date: Date
}

struct LauncherProvider: TimelineProvider {
    func placeholder(in context: Context) -> LauncherEntry { LauncherEntry(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (LauncherEntry) -> Void) { completion(LauncherEntry(date: Date())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LauncherEntry>) -> Void) {
        completion(Timeline(entries: [LauncherEntry(date: Date())], policy: .never))
    }
}

/// A round Lock Screen widget. Tapping it opens Silver on the camera.
struct LockScreenLauncher: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SilverLauncher", provider: LauncherProvider()) { _ in
            ZStack {
                AccessoryWidgetBackground()
                Text("S").font(.system(size: 28, weight: .bold, design: .rounded))
            }
            .containerBackground(for: .widget) { Color.clear }
            .widgetURL(URL(string: "cature://camera"))
            .accessibilityLabel("Open Silver camera")
        }
        .configurationDisplayName("Silver")
        .description("Open the Silver camera from your Lock Screen.")
        .supportedFamilies([.accessoryCircular])
    }
}

@available(iOSApplicationExtension 18.0, *)
struct CameraControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.cature.camera.open") {
            ControlWidgetButton(action: OpenSilverCameraIntent()) {
                Label("Silver", systemImage: "camera.aperture")
            }
        }
        .displayName("Silver Camera")
        .description("Open Silver ready to take a photograph.")
    }
}
