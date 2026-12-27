import SwiftUI
import SwiftData
import CatureCore

/// Digital film rolls: load one look for a fixed number of frames, optionally developed later.
struct FilmRollsScreen: View {
    @EnvironmentObject private var darkroom: Darkroom
    @EnvironmentObject private var camera: CameraModel
    @Query(sort: \FilmRollRecord.createdAt, order: .reverse) private var rolls: [FilmRollRecord]
    @State private var showNew = false
    @State private var rollToFinish: FilmRollRecord?

    private var active: FilmRollRecord? { rolls.first { $0.isActive } }

    var body: some View {
        SheetScaffold(title: "Film rolls") {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let roll = active {
                        SectionHeader(title: "In the camera")
                        activeCard(roll)
                    } else {
                        Card {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("No roll loaded").font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
                                Text("Without a roll the camera shoots freely with any film. Load a roll to commit to one look for a set number of frames.")
                                    .font(Theme.body(13)).foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                    Button("Load a new roll") { showNew = true }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("newRollButton")

                    let others = rolls.filter { !$0.isActive }
                    if !others.isEmpty {
                        SectionHeader(title: "Rolls").padding(.top, 6)
                        ForEach(others) { roll in
                            NavigationLink { FilmRollDetailView(roll: roll) } label: { RollRow(roll: roll) }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
        }
        .sheet(isPresented: $showNew) { NewRollSheet().presentationBackground(Theme.background) }
        .confirmationDialog("Rewind this roll?", isPresented: Binding(get: { rollToFinish != nil }, set: { if !$0 { rollToFinish = nil } }), titleVisibility: .visible) {
            Button("Rewind and finish") {
                if let roll = rollToFinish { darkroom.finish(roll); camera.reloadRoll() }
                rollToFinish = nil
            }
        } message: { Text("No more frames can be exposed on it. Frames waiting for the roll will be developed.") }
    }

    private func activeCard(_ roll: FilmRollRecord) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(roll.name).font(Theme.body(18, weight: .semibold)).foregroundStyle(Theme.text)
                    Spacer()
                    Text(roll.state.counter).font(Theme.mono(16, weight: .semibold)).foregroundStyle(Theme.amber)
                        .accessibilityLabel("Frame \(roll.state.counter)")
                }
                Text("\(roll.recipe?.name ?? roll.profile.name) · \(roll.policy.title)").font(Theme.body(13)).foregroundStyle(Theme.secondary)
                if let limit = roll.length.limit {
                    ProgressView(value: Double(min(roll.exposuresTaken, limit)), total: Double(limit)).tint(Theme.champagne)
                }
                HStack(spacing: 10) {
                    NavigationLink { FilmRollDetailView(roll: roll) } label: { Text("View frames") }.buttonStyle(SecondaryButtonStyle())
                    Button("Rewind") { rollToFinish = roll }.buttonStyle(SecondaryButtonStyle(color: Theme.amber))
                }
                Button("Take out without finishing") { darkroom.load(nil); camera.reloadRoll() }
                    .font(Theme.body(13)).foregroundStyle(Theme.secondary).frame(minHeight: Theme.minTouch)
            }
        }
    }
}

private struct RollRow: View {
    let roll: FilmRollRecord
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(roll.name).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
                Text("\(roll.recipe?.name ?? roll.profile.name) · \(roll.state.counter) · \(roll.finishedAt != nil ? "Finished" : "Paused")")
                    .font(Theme.body(12)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The frames on one roll. Undeveloped frames are counted, never shown.
struct FilmRollDetailView: View {
    let roll: FilmRollRecord
    @EnvironmentObject private var darkroom: Darkroom
    @EnvironmentObject private var camera: CameraModel
    @Environment(\.dismiss) private var dismiss
    @Query private var photos: [PhotoRecord]
    @State private var confirmDelete = false
    @State private var now = Date()
    @State private var opened: OpenedPhoto?

    init(roll: FilmRollRecord) {
        self.roll = roll
        let id = roll.id
        _photos = Query(filter: #Predicate<PhotoRecord> { $0.rollID == id }, sort: \PhotoRecord.capturedAt)
    }

    var body: some View {
        let developed = photos.filter { $0.isDeveloped(now: now) }
        let waiting = photos.filter { !$0.isDeveloped(now: now) }
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("\(roll.recipe?.name ?? roll.profile.name) · \(roll.length.title) · \(roll.policy.title)")
                        .font(Theme.body(13)).foregroundStyle(Theme.secondary)
                    if !waiting.isEmpty {
                        Card {
                            HStack(spacing: 10) {
                                Image(systemName: "hourglass").foregroundStyle(Theme.amber)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(waiting.count) frame\(waiting.count == 1 ? "" : "s") still developing")
                                        .font(Theme.body(14, weight: .semibold)).foregroundStyle(Theme.text)
                                    Text(waitingDetail(waiting)).font(Theme.body(12)).foregroundStyle(Theme.secondary)
                                }
                            }
                        }
                    }
                    if developed.isEmpty && waiting.isEmpty {
                        Text("Nothing has been exposed on this roll yet.").font(Theme.body(14)).foregroundStyle(Theme.secondary)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                        ForEach(developed) { photo in
                            Button { opened = OpenedPhoto(id: photo.id) } label: {
                                PhotoThumbnail(photo: photo).aspectRatio(1, contentMode: .fit)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !roll.isActive && roll.state.canExpose {
                        Button("Load this roll into the camera") { darkroom.load(roll); camera.reloadRoll(); dismiss() }.buttonStyle(PrimaryButtonStyle())
                    }
                    Button("Delete roll") { confirmDelete = true }.buttonStyle(SecondaryButtonStyle(color: Theme.danger))
                }
                .padding(16)
            }
        }
        .navigationTitle(roll.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Re-check development once a minute while the screen is open.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                now = Date()
            }
        }
        .fullScreenCover(item: $opened) { item in
            if let photo = photos.first(where: { $0.id == item.id }) {
                PhotoDetailScreen(photo: photo, among: photos.filter { $0.isDeveloped(now: now) }, backLabel: "Roll")
            }
        }
        .confirmationDialog("Delete this roll?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete roll, keep photographs") { remove(includingPhotos: false) }
            Button("Delete roll and its photographs", role: .destructive) { remove(includingPhotos: true) }
        }
    }

    private func remove(includingPhotos: Bool) {
        let wasActive = roll.isActive
        darkroom.delete(roll, includingPhotos: includingPhotos)
        if wasActive { camera.reloadRoll() }
        dismiss()
    }

    private func waitingDetail(_ waiting: [PhotoRecord]) -> String {
        if waiting.contains(where: { $0.awaitingRoll }) { return "They appear when the roll is finished or rewound." }
        if let next = waiting.compactMap(\.developsAt).min() {
            let f = RelativeDateTimeFormatter(); f.unitsStyle = .full
            return "Next frame is ready \(f.localizedString(for: next, relativeTo: now))."
        }
        return "They will appear soon."
    }
}

/// Create and load a roll.
struct NewRollSheet: View {
    @EnvironmentObject private var darkroom: Darkroom
    @EnvironmentObject private var camera: CameraModel
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \RecipeRecord.updatedAt, order: .reverse) private var savedRecipes: [RecipeRecord]
    @State private var name = ""
    @State private var profileID = ProfileLibrary.defaultProfileID
    @State private var recipeID: UUID?
    @State private var length: RollLength = .thirtySix
    @State private var policyIndex = 0

    private let policies: [(String, DevelopmentPolicy)] = [
        ("Straight away", .immediate),
        ("When the roll is finished", .whenRollCompletes),
        ("After 1 hour", .afterDelay(seconds: 3600)),
        ("After 24 hours", .afterDelay(seconds: 86_400)),
        ("After 3 days", .afterDelay(seconds: 259_200)),
    ]

    private var recipes: [Recipe] { savedRecipes.compactMap(\.recipe) + RecipeLibrary.bundled }

    var body: some View {
        SheetScaffold(title: "New roll") {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SectionHeader(title: "Name")
                    TextField("Summer '26", text: $name)
                        .font(Theme.body(16)).foregroundStyle(Theme.text)
                        .padding(.horizontal, 14).frame(minHeight: 48)
                        .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
                        .accessibilityIdentifier("rollNameField")

                    SectionHeader(title: "Film")
                    Card(padding: 4) {
                        Picker("Film", selection: Binding(get: { recipeID == nil ? profileID : "" }, set: { profileID = $0; recipeID = nil })) {
                            if recipeID != nil { Text("Using a recipe").tag("") }
                            ForEach(ProfileLibrary.all) { p in Text(p.name).tag(p.id) }
                        }
                        .pickerStyle(.menu).tint(Theme.champagne).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Card(padding: 4) {
                        Picker("Recipe", selection: $recipeID) {
                            Text("No recipe").tag(UUID?.none)
                            ForEach(recipes) { r in Text(r.name).tag(UUID?.some(r.id)) }
                        }
                        .pickerStyle(.menu).tint(Theme.champagne).frame(maxWidth: .infinity, alignment: .leading)
                    }

                    SectionHeader(title: "Length")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(RollLength.allCases, id: \.self) { l in
                                Chip(title: l == .unlimited ? "Unlimited" : "\(l.rawValue)", selected: length == l) { length = l }
                            }
                        }
                    }

                    SectionHeader(title: "Development")
                    VStack(spacing: 6) {
                        ForEach(Array(policies.enumerated()), id: \.offset) { index, item in
                            Button { Haptics.tick(); policyIndex = index } label: {
                                HStack {
                                    Text(item.0).font(Theme.body(15)).foregroundStyle(Theme.text)
                                    Spacer()
                                    if policyIndex == index { Image(systemName: "checkmark").foregroundStyle(Theme.amber) }
                                }
                                .padding(.horizontal, 14).frame(minHeight: 48)
                                .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.surface))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(policyIndex == index ? .isSelected : [])
                        }
                    }
                    Text("Until a frame is developed it is hidden everywhere in Silver and is not shared.")
                        .font(Theme.body(12)).foregroundStyle(Theme.secondary)

                    Button("Load roll") { create() }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("loadRollButton")
                        .padding(.top, 6)
                }
                .padding(16)
            }
        }
    }

    private func create() {
        let recipe = recipes.first { $0.id == recipeID }
        let film = recipe?.resolvedProfile ?? ProfileLibrary.profile(id: profileID) ?? ProfileLibrary.defaultProfile
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let roll = FilmRollRecord(name: trimmed.isEmpty ? "\(recipe?.name ?? film.name) roll" : String(trimmed.prefix(40)),
                                  profileID: film.id, recipeData: recipe.flatMap { try? RecipeCodec.encode($0) },
                                  length: length, policy: policies[policyIndex].1)
        darkroom.context.insert(roll)
        darkroom.load(roll)
        camera.reloadRoll()
        Haptics.success()
        dismiss()
    }
}
