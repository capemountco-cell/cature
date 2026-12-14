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
                    if let name = camera.recipeName {
                        cell(title: name, subtitle: "RECIPE", selected: true, favourite: false) {}
                    }
                    ForEach(profiles) { p in
                        cell(title: p.name, subtitle: p.family.title.uppercased(), selected: camera.recipeName == nil && camera.profile.id == p.id,
                             favourite: settings.favoriteProfileIDs.contains(p.id)) { camera.select(profile: p) }
                            .id(p.id)
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 52)
            .opacity(camera.isLookLocked ? 0.45 : 1)
            .onAppear { proxy.scrollTo(camera.profile.id, anchor: .center) }
            .onChange(of: camera.profile.id) { _, id in withAnimation { proxy.scrollTo(id, anchor: .center) } }
        }
        .accessibilityIdentifier("profileStrip")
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
