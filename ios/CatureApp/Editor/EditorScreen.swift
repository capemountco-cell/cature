import SwiftUI
import UIKit
import CatureCore

/// Non-destructive editor. Nothing touches the original file; Done stores the new parameters.
struct EditorScreen: View {
    let photo: PhotoRecord
    @StateObject private var model: EditorModel
    @EnvironmentObject private var darkroom: Darkroom
    @Environment(\.dismiss) private var dismiss

    @State private var confirmDiscard = false
    @State private var askRecipeName = false
    @State private var recipeName = ""
    @State private var toast: String?

    init(photo: PhotoRecord) {
        self.photo = photo
        _model = StateObject(wrappedValue: EditorModel(photo: photo))
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                preview
                panel
                tabBar
                bottomBar
            }
        }
        .preferredColorScheme(.dark)
        .toast($toast)
        .onAppear { model.start(photo: photo, darkroom: darkroom) }
        .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
        .alert("Save as recipe", isPresented: $askRecipeName) {
            TextField("Recipe name", text: $recipeName)
            Button("Save") { saveRecipe() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The film profile and every adjustment except the crop are saved so you can reuse this look.")
        }
    }

    // MARK: Preview

    private var preview: some View {
        GeometryReader { geo in
            ZStack {
                Color.clear
                if let image = model.image {
                    let fitted = EditorScreen.fit(image.size, in: CGSize(width: geo.size.width - 24, height: geo.size.height - 16))
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: fitted.width, height: fitted.height)
                        .overlay {
                            if model.tab == .crop && model.imageIsCropCanvas && !model.comparing {
                                CropOverlay(model: model, size: fitted)
                            }
                        }
                        .accessibilityLabel("Preview")
                } else if model.loadFailed {
                    EmptyState(systemName: "exclamationmark.triangle", title: "Couldn't open this photograph",
                               message: "The original file is missing or can't be read.")
                } else {
                    ProgressView().tint(Theme.champagne)
                }
                if model.comparing {
                    VStack {
                        Badge(text: "Original look", color: Theme.text, filled: true)
                        Spacer()
                    }
                    .padding(.top, 10)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static func fit(_ image: CGSize, in box: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0, box.width > 0, box.height > 0 else { return .zero }
        let s = min(box.width / image.width, box.height / image.height)
        return CGSize(width: (image.width * s).rounded(), height: (image.height * s).rounded())
    }

    // MARK: Panels

    private var panel: some View {
        ScrollView {
            Group {
                switch model.tab {
                case .look: LookPanel(model: model)
                case .light: LightPanel(model: model)
                case .colour: ColourPanel(model: model)
                case .effects: EffectsPanel(model: model)
                case .crop: CropPanel(model: model)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(height: 250)
        .background(Theme.background)
    }

    /// Pill segmented row.
    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(EditorTab.allCases) { tab in
                let selected = model.tab == tab
                Button {
                    Haptics.tick()
                    model.tab = tab
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: tab.systemImage).font(.system(size: 15, weight: .medium))
                        Text(tab.title).font(Theme.label(10))
                    }
                    .foregroundStyle(selected ? Theme.background : Theme.text)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Capsule().fill(selected ? Theme.champagne : Color.clear))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Theme.surface))
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    // MARK: Bottom actions (thumb zone)

    private var bottomBar: some View {
        HStack(spacing: 8) {
            roundButton("xmark", "Cancel") {
                if model.hasChanges { confirmDiscard = true } else { dismiss() }
            }
            roundButton("arrow.uturn.backward", "Undo", enabled: model.canUndo) { model.undo() }
            roundButton("arrow.uturn.forward", "Redo", enabled: model.canRedo) { model.redo() }
            compareButton
            moreMenu
            Button { done() } label: { Text("Done") }
                .buttonStyle(ThumbPillButtonStyle(primary: true, height: 56))
                .accessibilityHint("Saves your edits. The original file is not changed.")
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
    }

    private func roundButton(_ systemName: String, _ label: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 48, height: 56)
                .background(Capsule().fill(Theme.raised))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    /// Press and hold to see the look the photograph was taken with.
    private var compareButton: some View {
        Image(systemName: "rectangle.on.rectangle")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(model.comparing ? Theme.background : Theme.text)
            .frame(width: 48, height: 56)
            .background(Capsule().fill(model.comparing ? Theme.amber : Theme.raised))
            .contentShape(Capsule())
            .onLongPressGesture(minimumDuration: 60, maximumDistance: 80, perform: {}, onPressingChanged: { pressing in
                if pressing != model.comparing {
                    if pressing { Haptics.tap() }
                    model.comparing = pressing
                }
            })
            .accessibilityElement()
            .accessibilityLabel("Compare with original look")
            .accessibilityHint("Press and hold")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                model.comparing.toggle()
            }
    }

    private var moreMenu: some View {
        Menu {
            Button { model.copyLook(); toast = "Look copied." } label: { Label("Copy look", systemImage: "doc.on.doc") }
            Button { model.pasteLook(); toast = "Look pasted." } label: { Label("Paste look", systemImage: "doc.on.clipboard") }
                .disabled(!model.canPaste)
            Button {
                recipeName = model.profile.name
                askRecipeName = true
            } label: { Label("Save as recipe", systemImage: "square.and.arrow.down") }
            Button(role: .destructive) { model.resetAdjustments() } label: { Label("Reset adjustments", systemImage: "arrow.counterclockwise") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 48, height: 56)
                .background(Capsule().fill(Theme.raised))
        }
        .accessibilityLabel("More")
    }

    // MARK: Actions

    private func done() {
        if model.hasChanges {
            darkroom.apply(edits: model.edits.sanitized, profile: model.profile, to: photo)
            Haptics.success()
        }
        dismiss()
    }

    private func saveRecipe() {
        let name = recipeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { toast = "Give the recipe a name."; return }
        let profile = model.profile
        let embedded: FilmProfile? = ProfileLibrary.profile(id: profile.id) == nil ? profile : nil
        let recipe = Recipe(name: String(name.prefix(60)), baseProfileID: profile.id, embeddedProfile: embedded, edits: model.edits.sanitized)
        darkroom.save(recipe: recipe)
        Haptics.success()
        toast = "Saved recipe “\(recipe.name)”."
    }
}
