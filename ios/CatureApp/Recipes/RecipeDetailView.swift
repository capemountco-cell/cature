import SwiftUI
import CatureCore

/// One recipe: what it does, use it, share it (QR, link, file), rename or delete it.
struct RecipeDetailView: View {
    let recipe: Recipe
    /// The saved record, or nil for a bundled recipe.
    let record: RecipeRecord?
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var camera: CameraModel
    @EnvironmentObject private var darkroom: Darkroom
    @EnvironmentObject private var backend: Backend
    @Environment(\.dismiss) private var dismiss
    /// A short server link, made on request while signed in.
    @State private var cloudURL: URL?
    @State private var linkBusy = false
    @State private var showQR = false
    @State private var shareItems: [Any] = []
    @State private var showShare = false
    @State private var showRename = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var message: String?

    private var shareURL: URL? { try? RecipeCodec.shareURL(for: recipe) }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    LookSwatch(key: "detail-\(recipe.id.uuidString)-\(recipe.updatedAt.timeIntervalSince1970)", profile: recipe.resolvedProfile, edits: recipe.edits)
                        .aspectRatio(4.0 / 3.0, contentMode: .fit)
                    Text(recipe.name).font(Theme.title(26)).foregroundStyle(Theme.text)
                    Text("Built on \(recipe.resolvedProfile.name)").font(Theme.body(14)).foregroundStyle(Theme.champagne)
                    if !recipe.notes.isEmpty { Text(recipe.notes).font(Theme.body(14)).foregroundStyle(Theme.secondary) }

                    Button("Use in camera") {
                        guard !camera.isLookLocked else { message = "Rewind the loaded roll to change the look."; return }
                        camera.select(recipe: recipe)
                        if let record { record.useCount += 1; try? darkroom.context.save() }
                        app.destination = nil
                    }
                    .buttonStyle(PrimaryButtonStyle())

                    HStack(spacing: 10) {
                        Button("QR code") { showQRCode() }.buttonStyle(SecondaryButtonStyle())
                        Button(linkBusy ? "Making link…" : "Share a link") { shareLink() }.buttonStyle(SecondaryButtonStyle())
                        Button("File") { shareFile() }.buttonStyle(SecondaryButtonStyle())
                    }
                    .disabled(linkBusy)
                    if backend.isConfigured && backend.isSignedIn {
                        Text("Signed in: the link is short and stays up to date. Whoever opens it needs to be signed in to Silver too. The QR code and the file work for anyone, offline.")
                            .font(Theme.body(12)).foregroundStyle(Theme.secondary)
                    }
                    if record == nil {
                        Button("Save a copy to My recipes") {
                            var copy = recipe; copy.id = UUID(); copy.createdAt = Date(); copy.updatedAt = Date()
                            darkroom.save(recipe: copy)
                            message = "Saved to My recipes."
                        }.buttonStyle(SecondaryButtonStyle())
                    }

                    let rows = recipe.adjustmentSummary
                    if !rows.isEmpty {
                        SectionHeader(title: "Adjustments").padding(.top, 6)
                        Card(padding: 12) {
                            VStack(spacing: 8) {
                                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                                    HStack {
                                        Text(row.0).font(Theme.body(13)).foregroundStyle(Theme.text)
                                        Spacer()
                                        Text(row.1).font(Theme.mono(12)).foregroundStyle(Theme.amber)
                                    }
                                }
                            }
                        }
                    } else {
                        Text("This recipe uses the film exactly as it comes.").font(Theme.body(13)).foregroundStyle(Theme.secondary)
                    }

                    if record != nil {
                        HStack(spacing: 10) {
                            Button("Rename") { newName = recipe.name; showRename = true }.buttonStyle(SecondaryButtonStyle())
                            Button("Delete") { confirmDelete = true }.buttonStyle(SecondaryButtonStyle(color: Theme.danger))
                        }
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("Recipe")
        .navigationBarTitleDisplayMode(.inline)
        .toast($message)
        .sheet(isPresented: $showQR) { qrSheet.presentationDetents([.medium]).presentationBackground(Theme.surface) }
        .sheet(isPresented: $showShare) { ShareSheet(items: shareItems) }
        .alert("Rename recipe", isPresented: $showRename) {
            TextField("Name", text: $newName)
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                if let record, !name.isEmpty {
                    var updated = recipe; updated.name = String(name.prefix(60)); updated.updatedAt = Date()
                    record.update(updated); try? darkroom.context.save()
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this recipe?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete recipe", role: .destructive) { if let record { darkroom.delete(record) }; dismiss() }
        } message: { Text("Photographs already developed with it keep their look.") }
    }

    private var qrSheet: some View {
        VStack(spacing: 14) {
            Text(recipe.name).font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
            if let url = shareURL ?? cloudURL {
                QRCodeView(text: url.absoluteString).frame(width: 240, height: 240)
                Text(shareURL == nil ? "Scan with Silver while signed in: Looks → Recipes → Scan QR."
                                     : "Scan with Silver: Looks → Recipes → Scan QR.")
                    .font(Theme.body(13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
            } else {
                Text("This recipe is too large for a QR code. Share it as a file instead.")
                    .font(Theme.body(14)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(24)
    }

    private var canUseServerLinks: Bool { backend.isConfigured && backend.isSignedIn }

    /// Signed in: publish the recipe and share a short link. Otherwise the whole recipe travels inside the link.
    private func shareLink() {
        guard canUseServerLinks else {
            if let url = shareURL { shareItems = [url.absoluteString]; showShare = true }
            else { message = "This recipe is too large to share as a link. Share it as a file, or sign in to share a short link." }
            return
        }
        linkBusy = true
        Task {
            do {
                let url = try await backend.shareLink(for: recipe, record: record)
                cloudURL = url
                shareItems = [url.absoluteString]; showShare = true
            } catch let e {
                // The offline form still works when the server can't be reached.
                if let url = shareURL { shareItems = [url.absoluteString]; showShare = true }
                else { message = BackendErrorText.describe(e) }
            }
            linkBusy = false
        }
    }

    /// The QR code carries the whole recipe when it fits; a large recipe needs a short server link.
    private func showQRCode() {
        guard shareURL == nil, cloudURL == nil, canUseServerLinks else { showQR = true; return }
        linkBusy = true
        Task {
            do { cloudURL = try await backend.shareLink(for: recipe, record: record) } catch let e { message = BackendErrorText.describe(e) }
            linkBusy = false
            showQR = true
        }
    }

    private func shareFile() {
        guard let data = try? RecipeCodec.encode(recipe) else { message = "This recipe couldn't be exported."; return }
        let safe = recipe.name.components(separatedBy: CharacterSet.alphanumerics.union(.init(charactersIn: " -_")).inverted).joined()
        let url = PhotoStore.shared.exportURL(name: safe.isEmpty ? "Recipe" : safe, ext: Recipe.fileExtension)
        do {
            try data.write(to: url, options: .atomic)
            shareItems = [url]; showShare = true
        } catch { message = "This recipe couldn't be exported." }
    }
}

/// Confirmation shown when a recipe arrives by link, QR code or file. Nothing is saved until the user says so.
struct RecipeImportSheet: View {
    let recipe: Recipe
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var camera: CameraModel
    @EnvironmentObject private var darkroom: Darkroom
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Theme.surface.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Recipe received")
                Text(recipe.name).font(Theme.title(24)).foregroundStyle(Theme.text)
                Text("Built on \(recipe.resolvedProfile.name) · \(recipe.adjustmentSummary.count) adjustments")
                    .font(Theme.body(14)).foregroundStyle(Theme.champagne)
                if !recipe.notes.isEmpty { Text(recipe.notes).font(Theme.body(14)).foregroundStyle(Theme.secondary).lineLimit(4) }
                Spacer(minLength: 0)
                Button("Save to My recipes") {
                    darkroom.save(recipe: recipe, origin: "imported")
                    app.toast = "Recipe saved."
                    dismiss()
                }.buttonStyle(PrimaryButtonStyle())
                Button("Save and use in camera") {
                    darkroom.save(recipe: recipe, origin: "imported")
                    if camera.isLookLocked { app.toast = "Saved. Rewind the loaded roll to use it." } else { camera.select(recipe: recipe) }
                    dismiss()
                }.buttonStyle(SecondaryButtonStyle())
                Button("Discard", role: .cancel) { dismiss() }.buttonStyle(SecondaryButtonStyle(color: Theme.secondary))
            }
            .padding(20)
        }
    }
}
