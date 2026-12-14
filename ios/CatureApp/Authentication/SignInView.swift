import SwiftUI
import Supabase

/// Sign-in form: an emailed 6-digit code by default, or email and password.
/// It is only needed for shared albums; the camera, editor and library work without an account.
struct SignInView: View {
    @EnvironmentObject private var backend: Backend

    private enum Mode { case code, password }
    private enum Step { case enterEmail, enterCode }

    @State private var mode: Mode = .code
    @State private var step: Step = .enterEmail
    @State private var email = ""
    @State private var code = ""
    @State private var password = ""
    @State private var otpType: EmailOTPType = .email
    @State private var busy = false
    @State private var error: String?
    @State private var notice: String?
    @FocusState private var focused: Bool

    private var cleanEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var emailLooksValid: Bool {
        let parts = cleanEmail.split(separator: "@")
        return parts.count == 2 && parts[1].contains(".") && !cleanEmail.contains(" ")
    }
    private var cleanCode: String { code.filter(\.isNumber) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Theme.champagne)
                    .accessibilityHidden(true)
                Text(step == .enterCode ? "Enter your code" : "Sign in to share")
                    .font(Theme.title(26)).foregroundStyle(Theme.text)
                Text(explanation)
                    .font(Theme.body(15)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if step == .enterEmail {
                    ShareField(title: "Email address", text: $email, keyboard: .emailAddress, contentType: .emailAddress)
                        .focused($focused)
                    if mode == .password {
                        ShareField(title: "Password (6 or more characters)", text: $password, contentType: .password, secure: true)
                    }
                } else {
                    ShareField(title: "6-digit code", text: $code, keyboard: .numberPad, contentType: .oneTimeCode)
                        .focused($focused)
                }
                if let error { NoticeText(text: error) }
                if let notice { NoticeText(text: notice, color: Theme.champagne) }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) { actions }
        .background(Theme.background)
    }

    private var explanation: String {
        if step == .enterCode { return "We sent a 6-digit code to \(cleanEmail). It's valid for one hour." }
        return mode == .code
            ? "Shared albums need an account so friends can find each other. We'll email you a one-time code - no password to remember."
            : "Sign in with your email and password, or create an account."
    }

    @ViewBuilder private var actions: some View {
        BottomActions {
            if busy { ProgressView().tint(Theme.champagne).frame(height: 24) }
            if step == .enterCode {
                Button("Verify") { run { try await verify() } }
                    .buttonStyle(SharePillStyle())
                    .disabled(busy || cleanCode.count < 6)
                Button("Use a different email") { step = .enterEmail; code = ""; error = nil; notice = nil }
                    .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                    .disabled(busy)
            } else if mode == .code {
                Button("Email me a code") { run { try await sendCode() } }
                    .buttonStyle(SharePillStyle())
                    .disabled(busy || !emailLooksValid)
                Button("Use a password instead") { mode = .password; error = nil; notice = nil }
                    .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                    .disabled(busy)
            } else {
                Button("Sign in") { run { try await backend.signIn(email: cleanEmail, password: password) } }
                    .buttonStyle(SharePillStyle())
                    .disabled(busy || !emailLooksValid || password.count < 6)
                Button("Create account") { run { try await signUp() } }
                    .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                    .disabled(busy || !emailLooksValid || password.count < 6)
                Button("Use an emailed code instead") { mode = .code; error = nil; notice = nil }
                    .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                    .disabled(busy)
            }
        }
    }

    private func sendCode() async throws {
        try await backend.sendCode(email: cleanEmail)
        otpType = .email
        step = .enterCode
        notice = nil
    }

    private func verify() async throws {
        try await backend.verify(email: cleanEmail, code: cleanCode, type: otpType)
    }

    private func signUp() async throws {
        let needsConfirmation = try await backend.signUp(email: cleanEmail, password: password)
        if needsConfirmation {
            otpType = .signup
            step = .enterCode
            notice = "Account created. Enter the code from the confirmation email to finish."
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        focused = false
        busy = true; error = nil
        Task {
            do { try await work() } catch let e { error = BackendErrorText.describe(e) }
            busy = false
        }
    }
}
