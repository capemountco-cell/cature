import SwiftUI
import UIKit

/// Cature's visual language: OLED black, warm paper-white type, champagne and amber accents.
enum Theme {
    static let background = Color(hex: 0x090909)
    static let surface = Color(hex: 0x151515)
    static let raised = Color(hex: 0x202020)
    static let text = Color(hex: 0xF5F3EF)
    static let secondary = Color(hex: 0x969696)
    static let champagne = Color(hex: 0xC8B896)
    static let amber = Color(hex: 0xF47835)
    static let divider = Color(hex: 0x2B2B2B)
    static let danger = Color(hex: 0xE5534B)
    /// Translucent white used for frosted controls over pictures and dark surfaces.
    static let frost = Color.white.opacity(0.14)
    /// Fill of the main action on a screen.
    static let primaryFill = Color.white

    static let corner: CGFloat = 14
    static let minTouch: CGFloat = 44

    /// Small capitals used for labels, badges and section headers.
    static func label(_ size: CGFloat = 11, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .default)
    }
    /// Monospaced digits for exposure readouts and counters.
    static func mono(_ size: CGFloat = 13, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    static func title(_ size: CGFloat = 28) -> Font { .system(size: size, weight: .semibold, design: .default) }
    static func body(_ size: CGFloat = 15, weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

enum Haptics {
    static var enabled = true
    static func tap() { if enabled { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
    static func shutter() { if enabled { UIImpactFeedbackGenerator(style: .medium).impactOccurred() } }
    static func tick() { if enabled { UISelectionFeedbackGenerator().selectionChanged() } }
    static func success() { if enabled { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
    static func warning() { if enabled { UINotificationFeedbackGenerator().notificationOccurred(.warning) } }
}
