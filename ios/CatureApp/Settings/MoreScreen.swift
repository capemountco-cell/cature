import SwiftUI

/// Where the standard dial's corner leads: the other places in Silver, and the choice of dial.
/// A small sheet that slides up over the running camera and stops short of half the screen.
/// Swipe it down, or tap the picture above it, to put it away.
struct MoreSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var pull: CGFloat = 0

    var body: some View {
        // Two states only: fully up, or fully away. The sheet is always in the tree and is moved
        // well past the bottom edge when closed, so it can never come to rest part-way.
        ZStack(alignment: .bottom) {
            scrim
                .opacity(app.showMore ? 1 : 0)
                .allowsHitTesting(app.showMore)
            panel
                .offset(y: app.showMore ? max(0, pull) : (reduceMotion ? 0 : 900))
                .opacity(app.showMore || !reduceMotion ? 1 : 0)
                .allowsHitTesting(app.showMore)
        }
        .accessibilityHidden(!app.showMore)
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: app.showMore)
    }

    private func close() { app.showMore = false }

    private var scrim: some View {
        Color.black.opacity(0.45)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture { close() }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("moreClose")
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
    }

    private var panel: some View {
        let columns: [GridItem] = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return VStack(alignment: .leading, spacing: 0) {
            Capsule().fill(Color.white.opacity(0.55))
                .frame(width: 36, height: 5)
                .frame(maxWidth: .infinity, minHeight: 22)
                .accessibilityHidden(true)
            Button {
                Haptics.tap()
                app.showMore = false
                app.showPoses = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "figure.stand").font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.champagne)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Poses").font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
                        Text("A figure in the viewfinder to match").font(Theme.body(13)).foregroundStyle(Theme.text.opacity(0.75))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.frost))
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Guides you or your friends into a pose")
            .accessibilityIdentifier("posesButton")
            .padding(.bottom, 10)
            LazyVGrid(columns: columns, spacing: 10) {
                tile("Albums", hint: "Share with people you choose", id: "albumsButton", to: .albums)
                tile("Rolls", hint: "Shoot a set with one film", id: "rollsButton", to: .rolls)
                tile("Looks", hint: "Every film and recipe", id: "looksButton", to: .looks)
                tile("Settings", hint: "", id: "settingsButton", to: .settings)
            }
            SectionHeader(title: "Dial").padding(.top, 16).padding(.bottom, 8)
            DialStylePicker()
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .background(shape.fill(Color(hex: 0x161616)).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { shape.stroke(Color.white.opacity(0.18), lineWidth: 1).allowsHitTesting(false) }
        .environment(\.colorScheme, .dark)
        .gesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .updating($pull) { value, state, _ in state = value.translation.height }
                .onEnded { value in
                    // Any real downward swipe closes it; there is no half-way position.
                    if value.translation.height > 36 || value.predictedEndTranslation.height > 110 { close() }
                }
        )
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: pull)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(app.showMore ? .isModal : [])
        .accessibilityAction(.escape) { close() }
        .accessibilityIdentifier("moreSheet")
    }

    private func tile(_ title: String, hint: String, id: String, to destination: AppDestination) -> some View {
        Button {
            Haptics.tap()
            app.showMore = false
            app.destination = destination
        } label: {
            Text(title).font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.frost))
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint(hint)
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
