import SwiftUI

/// A 44 pt icon button.
struct IconButton: View {
    let systemName: String
    var label: String
    var tint: Color = Theme.text
    var active: Bool = false
    var size: CGFloat = 18
    let action: () -> Void

    var body: some View {
        Button(action: { Haptics.tap(); action() }) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(active ? Theme.amber : tint)
                .frame(width: Theme.minTouch, height: Theme.minTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Small rounded text badge (format, counters, status).
struct Badge: View {
    let text: String
    var color: Color = Theme.champagne
    var filled: Bool = false

    var body: some View {
        Text(text.uppercased())
            .font(Theme.label(10, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(filled ? Theme.background : color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 4).fill(filled ? color : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(color.opacity(filled ? 0 : 0.7), lineWidth: 1))
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.champagne
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.body(16, weight: .semibold))
            .foregroundStyle(Theme.background)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(RoundedRectangle(cornerRadius: Theme.corner).fill(color.opacity(configuration.isPressed ? 0.7 : 1)))
    }
}

/// Large capsule button for the thumb zone. Springs when pressed.
struct PillButtonStyle: ButtonStyle {
    var primary = false
    var height: CGFloat = 64
    var color: Color? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.body(17, weight: primary ? .bold : .semibold))
            .foregroundStyle(primary ? Theme.background : (color ?? Theme.text))
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Capsule().fill(primary ? (color ?? Theme.primaryFill) : Theme.frost))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

/// Soft spring on press, used by round tools and the capture slab.
struct LiquidPressStyle: ButtonStyle {
    var scale: CGFloat = 0.9
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    var color: Color = Theme.text
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.body(16, weight: .medium))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.raised.opacity(configuration.isPressed ? 0.6 : 1)))
    }
}

/// Selectable capsule used for modes, filters and options.
struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: { Haptics.tick(); action() }) {
            Text(title)
                .font(Theme.body(13, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.background : Theme.text)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .background(Capsule().fill(selected ? Theme.champagne : Theme.raised))
                .frame(minHeight: Theme.minTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title.uppercased())
            .font(Theme.label(11))
            .tracking(1.2)
            .foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Rounded panel on the surface colour.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
    }
}

/// Slider with a label, a numeric readout and double-tap to reset. Reports when a drag starts and ends
/// so the editor can render at draft quality while moving and commit one undo step at the end.
struct ParameterSlider: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -100...100
    var defaultValue: Double = 0
    var format: (Double) -> String = { String(format: "%+.0f", $0) }
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).font(Theme.body(13)).foregroundStyle(Theme.text)
                Spacer()
                Text(format(value))
                    .font(Theme.mono(12))
                    .foregroundStyle(abs(value - defaultValue) > 1e-6 ? Theme.amber : Theme.secondary)
            }
            Slider(value: $value, in: range, onEditingChanged: onEditingChanged)
                .tint(Theme.champagne)
                .frame(minHeight: 34)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            Haptics.tick()
            onEditingChanged(true); value = defaultValue; onEditingChanged(false)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { direction in
            let step = (range.upperBound - range.lowerBound) / 40
            onEditingChanged(true)
            value = min(range.upperBound, max(range.lowerBound, value + (direction == .increment ? step : -step)))
            onEditingChanged(false)
        }
    }
}

/// Brief message shown over content, then dismissed.
struct ToastView: View {
    let message: String
    var body: some View {
        Text(message)
            .font(Theme.body(13, weight: .medium))
            .foregroundStyle(Theme.text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Capsule().fill(Theme.raised.opacity(0.95)))
            .overlay(Capsule().stroke(Theme.divider, lineWidth: 1))
            .padding(.horizontal, 24)
            .accessibilityAddTraits(.isStaticText)
    }
}

struct EmptyState: View {
    let systemName: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemName).font(.system(size: 34, weight: .light)).foregroundStyle(Theme.champagne)
            Text(title).font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
            Text(message).font(Theme.body(14)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Standard full-screen sheet chrome: black background, title, close button.
struct SheetScaffold<Content: View>: View {
    let title: String
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                content
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(Theme.text) }
                        .accessibilityLabel("Close")
                }
            }
        }
        .tint(Theme.champagne)
    }
}

extension View {
    func toast(_ message: Binding<String?>) -> some View {
        overlay(alignment: .top) {
            if let text = message.wrappedValue {
                ToastView(message: text)
                    .padding(.top, 60)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: text) {
                        try? await Task.sleep(nanoseconds: 2_600_000_000)
                        withAnimation { message.wrappedValue = nil }
                    }
            }
        }
        .animation(.easeOut(duration: 0.2), value: message.wrappedValue)
    }
}
