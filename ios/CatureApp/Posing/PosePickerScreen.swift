import SwiftUI
import PhotosUI
import CatureCore

/// Choosing a pose. Opens over the running camera; tapping a pose puts it in the viewfinder.
struct PosePickerScreen: View {
    @ObservedObject var coach: PoseCoach
    var frontCamera: Bool
    var onDone: () -> Void

    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var photoItem: PhotosPickerItem?
    @State private var photoJob: PhotoPoseJob?

    enum Filter: Hashable {
        case all, popular, category(Pose.Category), yours
        var title: String {
            switch self {
            case .all: return "All"
            case .popular: return "Popular"
            case .category(let c): return c.title
            case .yours: return "Yours"
            }
        }
        var id: String {
            switch self {
            case .all: return "all"
            case .popular: return "popular"
            case .category(let c): return c.rawValue
            case .yours: return "yours"
            }
        }
    }

    private var filters: [Filter] { [.all, .popular] + Pose.Category.allCases.map { .category($0) } + [.yours] }

    private var shown: [Pose] {
        if filter == .popular {
            return PoseLibrary.popular.compactMap { id in coach.allPoses.first { $0.id == id } }.filter { $0.matches(query) }
        }
        return coach.allPoses.filter { pose in
            let kind: Bool
            switch filter {
            case .all, .popular: kind = true
            case .category(let c): kind = pose.category == c
            case .yours: kind = pose.isCustom || coach.isFavourite(pose)
            }
            return kind && pose.matches(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            buildPicker
            search
            chips
            ScrollView {
                if shown.isEmpty {
                    Text(filter == .yours && query.isEmpty
                         ? "Poses you make from your photographs, and ones you mark with the heart, appear here."
                         : "No pose matches “\(query)”.")
                        .font(Theme.body(15)).foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 24)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(shown) { card($0) }
                    }
                    .padding(.bottom, 24)
                }
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .background(Color(hex: 0x0B0B0B).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoJob = PhotoPoseJob(item: item)
            photoItem = nil
        }
        .sheet(item: $photoJob) { job in
            PoseFromPhotoSheet(job: job, build: coach.build, onSave: { pose in
                coach.save(custom: pose)
                coach.start(pose, frontCamera: frontCamera)
                photoJob = nil
                onDone()
            }, onCancel: { photoJob = nil })
        }
    }

    private var header: some View {
        HStack {
            Text("Poses").font(Theme.body(26, weight: .bold)).foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                Text("From a photo").font(Theme.body(14, weight: .semibold)).foregroundStyle(Theme.champagne)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .background(Capsule().fill(Theme.frost))
            }
            .accessibilityHint("Pick a photograph; Silver finds the pose in it on this iPhone")
            .accessibilityIdentifier("poseFromPhoto")
            Button { onDone() } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Theme.frost))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("posePickerClose")
        }
    }

    /// The figure's shape: only how it is drawn changes.
    private var buildPicker: some View {
        HStack(spacing: 4) {
            ForEach(FigureBuild.allCases, id: \.self) { b in
                let on = coach.build == b
                Button { Haptics.tick(); coach.build = b } label: {
                    Text(b.title).font(Theme.body(14, weight: .semibold))
                        .foregroundStyle(on ? Color.black : Theme.text)
                        .padding(.horizontal, 18).frame(minHeight: 44)
                        .background(Capsule().fill(on ? Theme.text : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("poseBuild.\(b.rawValue)")
            }
        }
        .padding(3)
        .background(Capsule().fill(Color(hex: 0x1A1A1A)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Figure")
    }

    private var search: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary).accessibilityHidden(true)
            TextField("Search poses", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(Theme.text)
                .accessibilityIdentifier("poseSearch")
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary).frame(width: 44, height: 44) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 16)
        .frame(minHeight: 44)
        .background(Capsule().fill(Color(hex: 0x1A1A1A)))
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(filters, id: \.self) { f in
                    let on = f == filter
                    Button { Haptics.tick(); filter = f } label: {
                        Text(f.title).font(Theme.body(14, weight: .medium))
                            .foregroundStyle(on ? Color.black : Theme.text)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .background(Capsule().fill(on ? Theme.text : Color(hex: 0x1E1E1E)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("poseFilter.\(f.id)")
                }
            }
        }
    }

    private func card(_ pose: Pose) -> some View {
        let fav = coach.isFavourite(pose)
        return ZStack(alignment: .topTrailing) {
            Button {
                Haptics.tap()
                coach.start(pose, frontCamera: frontCamera)
                onDone()
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    PoseThumbnail(pose: pose, build: coach.build)
                        .frame(maxWidth: .infinity).frame(height: 190)
                        .padding(.top, 6)
                    Text(pose.name).font(Theme.body(14, weight: .semibold)).foregroundStyle(Theme.text)
                        .lineLimit(2).multilineTextAlignment(.leading)
                        .padding(.horizontal, 12).padding(.bottom, 12)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                }
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(hex: 0x1B1B1B)))
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(pose.name)
            .accessibilityValue("\(pose.category.title)\(pose.people > 1 ? ", \(pose.people) people" : "")\(pose.isCustom ? ", yours" : "")")
            .accessibilityHint("Opens the camera with this pose")
            .accessibilityIdentifier("pose.\(pose.id)")
            .contextMenu {
                if pose.isCustom {
                    Button(role: .destructive) { coach.delete(custom: pose) } label: { Label("Delete pose", systemImage: "trash") }
                }
            }

            Button { Haptics.tick(); coach.toggleFavourite(pose) } label: {
                Image(systemName: fav ? "heart.fill" : "heart")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(fav ? Theme.champagne : Theme.text.opacity(0.8))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(fav ? "Remove \(pose.name) from favourites" : "Add \(pose.name) to favourites")
            .accessibilityIdentifier("poseFavourite.\(pose.id)")
        }
    }
}
