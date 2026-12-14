import SwiftUI
import CatureCore

/// Horizontal film picker under the viewfinder: favourites first, then every bundled profile.
struct ProfileStrip: View {
    @EnvironmentObject private var camera: CameraModel
    @EnvironmentObject private var settings: AppSettings

    private var profiles: [FilmProfile] {
        let favourites = settings.favoriteProfileIDs.compactMap { ProfileLibrary.profile(id: $0) }
        let rest = ProfileLibrary.all.filter { !settings.favoriteProfileIDs.contains($0.id) }
        return favourites + rest
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    autoCell
                    if let name = camera.recipeName {
                        cell(title: name, subtitle: "RECIPE", selected: true, favourite: false) {}
                    }
                    ForEach(profiles) { p in
                        cell(title: p.name, subtitle: p.family.title.uppercased(), selected: !camera.isAutoLookActive && camera.recipeName == nil && camera.profile.id == p.id,
                             favourite: settings.favoriteProfileIDs.contains(p.id)) { camera.select(profile: p) }
                            .id(p.id)
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 52)
            .opacity(camera.isLookLocked ? 0.45 : 1)
            .onAppear { proxy.scrollTo(camera.isAutoLookActive ? "auto" : camera.profile.id, anchor: camera.isAutoLookActive ? .leading : .center) }
            .onChange(of: camera.profile.id) { _, id in
                // While Cature is choosing, the strip stays on the Auto pill instead of jumping about.
                guard !camera.isAutoLookActive else { return }
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: settings.autoLook) { _, on in
                if on { withAnimation { proxy.scrollTo("auto", anchor: .leading) } }
            }
        }
        .accessibilityIdentifier("profileStrip")
    }

    /// First in the strip: Cature chooses. Shows the scene it sees and the film it picked.
    private var autoCell: some View {
        let on = camera.isAutoLookActive
        return Button {
            Haptics.tick()
            if !on { camera.enableAutoLook() }
        } label: {
            VStack(spacing: 2) {
                HStack(spacing: 3) {
                    Image(systemName: "sparkles").font(.system(size: 8, weight: .semibold))
                    Text(on ? "AUTO · \(camera.scene.title.uppercased())" : "AUTO").font(Theme.label(8)).tracking(0.8)
                }
                .foregroundStyle(on ? Theme.background.opacity(0.7) : Theme.secondary)
                Text(on ? camera.profile.name : "Choose for me").font(Theme.body(13, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? Theme.background : Theme.text).lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(minWidth: 96, minHeight: Theme.minTouch)
            .background(Capsule().fill(on ? Theme.amber : Theme.surface))
        }
        .buttonStyle(.plain)
        .id("auto")
        .accessibilityIdentifier("autoLookButton")
        .accessibilityLabel(on ? "Auto look is on. \(camera.scene.title) scene, using \(camera.profile.name)" : "Auto look. Let Cature choose the film")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func cell(title: String, subtitle: String, selected: Bool, favourite: Bool, action: @escaping () -> Void) -> some View {
        Button(action: { Haptics.tick(); action() }) {
            VStack(spacing: 2) {
                HStack(spacing: 3) {
                    if favourite { Image(systemName: "star.fill").font(.system(size: 7)).foregroundStyle(Theme.champagne) }
                    Text(subtitle).font(Theme.label(8)).tracking(0.8).foregroundStyle(selected ? Theme.background.opacity(0.7) : Theme.secondary)
                }
                Text(title).font(Theme.body(13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.background : Theme.text).lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(minWidth: 72, minHeight: Theme.minTouch)
            .background(Capsule().fill(selected ? Theme.champagne : Theme.surface))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(subtitle.lowercased())")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
