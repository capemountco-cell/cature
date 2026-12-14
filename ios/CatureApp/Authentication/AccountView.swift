import SwiftUI
import PhotosUI
import UIKit

/// Account page inside Settings: who is signed in, the name friends see, sign out, delete account.
struct AccountView: View {
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var busy = false
    @State private var message: String?
    @State private var error: String?
    @State private var showDelete = false
    @State private var confirmSignOut = false
    @State private var pickedItem: PhotosPickerItem?
    @State private var showPhotosPicker = false
    @State private var showLibraryPicker = false
    @State private var avatarBusy = false
    /// What happened to the account, shown after it was deleted (the page then shows the sign-in form).
    @State private var deletionNotice: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if !backend.isConfigured {
                EmptyState(systemName: "icloud.slash", title: "Sharing unavailable",
                           message: "This build of Silver has no sharing server configured. Everything else works on this device.")
            } else if backend.isSignedIn {
                signedIn
            } else {
                VStack(spacing: 0) {
                    if let deletionNotice {
                        NoticeText(text: deletionNotice, color: Theme.champagne)
                            .padding(.horizontal, 20).padding(.top, 12)
                    }
                    SignInView()
                }
            }
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.background, for: .navigationBar)
        .onAppear { name = backend.displayName }
        .onChange(of: backend.displayName) { _, new in if name.isEmpty { name = new } }
        .sheet(isPresented: $showDelete) {
            DeleteAccountSheet { notice in deletionNotice = notice }
                .environmentObject(backend).presentationDetents([.large])
        }
        .photosPicker(isPresented: $showPhotosPicker, selection: $pickedItem, matching: .images)
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            pickedItem = nil
            setAvatar {
                guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                    throw BackendError.message("That picture couldn't be read.")
                }
                return image
            }
        }
        .sheet(isPresented: $showLibraryPicker) {
            SinglePhotoPickerSheet(title: "Profile picture",
                                   explanation: "A small square copy is uploaded, without location data. People you share an album with can see it.",
                                   actionTitle: "Use this photograph") { photo in
                let file = backend.darkroom.previewURL(photo).path
                setAvatar {
                    guard let image = UIImage(contentsOfFile: file) else {
                        throw BackendError.message("That photograph hasn't been developed yet.")
                    }
                    return image
                }
            }
            .environmentObject(backend)
        }
        .confirmationDialog("Sign out of Silver on this device?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await backend.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your photographs stay on this device. Uploads that haven't finished will wait until you sign in again.")
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var signedIn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeader(title: backend.isDeviceAccount ? "Sharing as" : "Signed in as")
                        Text(backend.isDeviceAccount ? "\(backend.displayName.isEmpty ? "You" : backend.displayName) on this iPhone" : (backend.userEmail ?? "Your account"))
                            .font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
                        Text("An account is only used for shared albums. Your library, originals and edits stay on this device.")
                            .font(Theme.body(13)).foregroundStyle(Theme.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Picture friends see")
                    HStack(spacing: 14) {
                        AvatarView(path: backend.avatarPath, size: 72)
                        if avatarBusy { ProgressView().tint(Theme.champagne) }
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 10) {
                        Button("Silver library") { showLibraryPicker = true }
                            .buttonStyle(SharePillStyle(kind: .secondary, height: 52))
                        Button("Camera roll") { showPhotosPicker = true }
                            .buttonStyle(SharePillStyle(kind: .secondary, height: 52))
                    }
                    if backend.avatarPath != nil {
                        Button("Remove picture") {
                            avatarBusy = true; error = nil; message = nil
                            Task {
                                do { try await backend.removeAvatar() } catch let e { error = BackendErrorText.describe(e) }
                                avatarBusy = false
                            }
                        }
                        .buttonStyle(SharePillStyle(kind: .secondary, height: 52))
                    }
                    Text("Optional. Shown next to your name to people you share an album with.")
                        .font(Theme.body(12)).foregroundStyle(Theme.secondary)
                }
                .disabled(avatarBusy)
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "Name friends see")
                    ShareField(title: "Display name", text: $name, contentType: .name)
                    Text("Shown to people you share an album with. Up to 40 characters.")
                        .font(Theme.body(12)).foregroundStyle(Theme.secondary)
                }
                if let message { NoticeText(text: message, color: Theme.champagne) }
                if let error { NoticeText(text: error) }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            BottomActions {
                Button(busy ? "Saving…" : "Save name") { saveName() }
                    .buttonStyle(SharePillStyle())
                    .disabled(busy || trimmedName.isEmpty || trimmedName == backend.displayName)
                Button("Sign out") { confirmSignOut = true }
                    .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                Button("Delete account…") { showDelete = true }
                    .buttonStyle(SharePillStyle(kind: .destructive, height: 56))
            }
        }
    }

    private func setAvatar(_ load: @escaping () async throws -> UIImage) {
        avatarBusy = true; error = nil; message = nil
        Task {
            do {
                try await backend.setAvatar(try await load())
                Haptics.success()
                message = "Picture updated."
            } catch let e { error = BackendErrorText.describe(e) }
            avatarBusy = false
        }
    }

    private func saveName() {
        busy = true; error = nil; message = nil
        Task {
            do {
                let row = try await backend.ensureProfile(name: trimmedName)
                name = row.displayName
                message = "Saved."
            } catch let e { error = BackendErrorText.describe(e) }
            busy = false
        }
    }
}

/// Typed confirmation before the account and everything shared from it is deleted.
private struct DeleteAccountSheet: View {
    /// Receives a plain sentence saying what was deleted.
    let onDeleted: (String) -> Void
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Delete your account").font(Theme.title(26)).foregroundStyle(Theme.text)
                    Text("This removes your profile, every album you own, and every photograph you shared - for everyone in those albums. It can't be undone.\n\nPhotographs in your library on this device are not touched.")
                        .font(Theme.body(15)).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    SectionHeader(title: "Type DELETE to confirm")
                    ShareField(title: "DELETE", text: $typed)
                    if let error { NoticeText(text: error) }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom) {
            BottomActions {
                if busy { ProgressView().tint(Theme.champagne) }
                Button("Delete everything I shared") { delete() }
                    .buttonStyle(SharePillStyle(kind: .destructive))
                    .disabled(busy || typed.trimmingCharacters(in: .whitespaces).uppercased() != "DELETE")
                Button("Keep my account") { dismiss() }
                    .buttonStyle(SharePillStyle(kind: .secondary, height: 56))
                    .disabled(busy)
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func delete() {
        busy = true; error = nil
        Task {
            do {
                let identityDeleted = try await backend.deleteAccount()
                onDeleted(identityDeleted
                    ? "Your account and sign-in were deleted."
                    : "Your Silver data was deleted. Your sign-in was kept because it existed before Silver and may be used by another app.")
                dismiss()
            } catch let e {
                error = BackendErrorText.describe(e)
            }
            busy = false
        }
    }
}
