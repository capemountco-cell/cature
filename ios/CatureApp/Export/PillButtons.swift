import SwiftUI

/// Large thumb-reachable pill used for the bottom actions of the gallery, editor and export screens.
struct ThumbPillButtonStyle: ButtonStyle {
    var primary: Bool = true
    var height: CGFloat = 64
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        ThumbPillBody(label: configuration.label, pressed: configuration.isPressed, primary: primary, height: height, tint: tint)
    }
}

private struct ThumbPillBody<Label: View>: View {
    let label: Label
    let pressed: Bool
    let primary: Bool
    let height: CGFloat
    let tint: Color?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        label
            .font(Theme.body(17, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(primary ? Theme.background : (tint ?? Theme.text))
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Capsule().fill(primary ? (tint ?? Theme.primaryFill) : Theme.frost))
            .opacity(isEnabled ? (pressed ? 0.7 : 1) : 0.4)
            .contentShape(Capsule())
    }
}
