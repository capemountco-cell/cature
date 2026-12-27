import SwiftUI
import Supabase

/// The first time Shared albums opens: just the name friends will see. No email, no password.
/// Silver signs this iPhone in with its own private identity (see `DeviceIdentity`).
/// The camera, editor and library work without any of this.
struct SignInView: View {
    @EnvironmentObject private var backend: Backend

    @State private var name = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focused: Bool

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Share with friends")
                    .font(Theme.title(28)).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                Text("No account and no email. Invite people with a QR code and a PIN, or scan theirs to join.")
                    .font(Theme.body(15)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("YOUR NAME, SO FRIENDS KNOW WHO TOOK WHAT")
                    .font(Theme.label(12, weight: .semibold)).tracking(0.8)
                    .foregroundStyle(Theme.secondary)
                    .padding(.top, 10)
                    .accessibilityHidden(true)
                ShareField(title: "Your name", text: $name, contentType: .givenName, capitalization: .words)
                    .focused($focused)
                    .submitLabel(.go)
                    .onSubmit { start() }
                if let error { NoticeText(text: error) }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            BottomActions {
                if busy { ProgressView().tint(Theme.champagne).frame(height: 24) }
                Button("Start sharing") { start() }
                    .buttonStyle(SharePillStyle())
                    .disabled(busy || cleanName.isEmpty)
                    .accessibilityIdentifier("startSharing")
            }
        }
        .background(Theme.background)
        .onAppear { if name.isEmpty { name = backend.settings.displayName } }
    }

    private func start() {
        guard !cleanName.isEmpty, !busy else { return }
        focused = false
        busy = true; error = nil
        Task {
            do { try await backend.startSharing(name: cleanName) } catch let e { error = BackendErrorText.describe(e) }
            busy = false
        }
    }
}
