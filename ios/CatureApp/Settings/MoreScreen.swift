import SwiftUI

/// Where the standard dial's corner leads: the other places in Silver, and the choice of dial.
struct MoreScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        SheetScaffold(title: "More") {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    row("Albums", "Share with people you choose", id: "albumsButton") { app.destination = .albums }
                    row("Rolls", "Shoot a set with one film", id: "rollsButton") { app.destination = .rolls }
                    row("Looks", "Every film and recipe", id: "looksButton") { app.destination = .looks }
                    row("Settings", nil, id: "settingsButton") { app.destination = .settings }
                    SectionHeader(title: "Dial").padding(.top, 10)
                    DialStylePicker()
                }
                .padding(16)
            }
        }
    }

    private func row(_ title: String, _ note: String?, id: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.body(18, weight: .semibold)).foregroundStyle(Theme.text)
                if let note { Text(note).font(Theme.body(13)).foregroundStyle(Theme.text.opacity(0.75)) }
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.frost))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

/// Standard or Advanced, as two large buttons. Used on More and in Settings.
struct DialStylePicker: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                choice("Standard", advanced: false)
                choice("Advanced", advanced: true)
            }
            Text("Standard keeps brightness, flash, camera and look. Advanced adds ISO, shutter, white balance, focus, timer, lens and capture mode.")
                .font(Theme.body(13)).foregroundStyle(Theme.text.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func choice(_ title: String, advanced: Bool) -> some View {
        let selected = settings.advancedDial == advanced
        return Button {
            Haptics.tap()
            settings.advancedDial = advanced
        } label: {
            Text(title).font(Theme.body(17, weight: .semibold))
                .foregroundStyle(selected ? Color.black : Theme.text)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Capsule().fill(selected ? Color.white : Theme.frost))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(advanced ? "dialAdvanced" : "dialStandard")
    }
}
