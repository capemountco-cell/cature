import SwiftUI
import UIKit

/// Large one-thumb pill used for the actions at the bottom of sharing screens.
struct SharePillStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive }
    var kind: Kind = .primary
    var height: CGFloat = 64
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = kind == .primary ? Theme.primaryFill : Theme.frost
        let text: Color = kind == .primary ? Theme.background : (kind == .destructive ? Theme.danger : Theme.text)
        return configuration.label
            .font(Theme.body(17, weight: .semibold))
            .foregroundStyle(text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Capsule().fill(fill.opacity(configuration.isPressed ? 0.75 : 1)))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}

/// Bottom action area: stacked pills over a fade, inside the safe area.
struct BottomActions<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 10) { content }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background(
                LinearGradient(colors: [Theme.background.opacity(0), Theme.background, Theme.background], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .bottom)
            )
    }
}

/// Inline error or notice text.
struct NoticeText: View {
    let text: String
    var color: Color = Theme.danger
    var body: some View {
        Text(text)
            .font(Theme.body(14))
            .foregroundStyle(color)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// System share sheet.
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Text field styled for the dark sheets.
struct ShareField: View {
    let title: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var contentType: UITextContentType?
    var secure = false
    var capitalization: TextInputAutocapitalization = .never

    var body: some View {
        Group {
            if secure {
                SecureField("", text: $text, prompt: Text(title).foregroundColor(Theme.secondary))
            } else {
                TextField("", text: $text, prompt: Text(title).foregroundColor(Theme.secondary))
                    .keyboardType(keyboard)
            }
        }
        .textContentType(contentType)
        .textInputAutocapitalization(capitalization)
        .autocorrectionDisabled()
        .font(Theme.body(17))
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 18)
        .frame(minHeight: 56)
        .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner).stroke(Theme.divider, lineWidth: 1))
        .accessibilityLabel(title)
    }
}

enum ShareFormat {
    static func dateTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = Calendar.current.isDateInToday(date) ? .none : .medium
        f.timeStyle = .short
        let s = f.string(from: date)
        return Calendar.current.isDateInToday(date) ? "today at \(s)" : s
    }
}
