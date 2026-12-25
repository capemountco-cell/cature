import SwiftUI
import PhotosUI
import ImageIO
import CatureCore

/// One photograph picked to make a pose from.
struct PhotoPoseJob: Identifiable {
    let id = UUID()
    let item: PhotosPickerItem
}

/// Finds the people in a picked photograph and keeps only their pose: joint positions, never the
/// picture. The photograph is read on this iPhone, not changed and not sent anywhere.
struct PoseFromPhotoSheet: View {
    let job: PhotoPoseJob
    var build: FigureBuild = .women
    var onSave: (Pose) -> Void
    var onCancel: () -> Void

    @State private var image: CGImage?
    @State private var people: [Skeleton] = []
    @State private var state: Phase = .loading
    @State private var name = ""
    @FocusState private var naming: Bool

    enum Phase: Equatable { case loading, ready, nobody, tooMany, failed }

    var body: some View {
        VStack(spacing: 12) {
            preview
            switch state {
            case .loading:
                ProgressView("Finding the pose…").tint(Theme.text).foregroundStyle(Theme.text).frame(minHeight: 120)
            case .ready:
                VStack(alignment: .leading, spacing: 6) {
                    Text("Name").font(Theme.body(13)).foregroundStyle(Theme.secondary)
                    TextField("Name", text: $name)
                        .focused($naming)
                        .submitLabel(.done)
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: 0x1A1A1A)))
                        .foregroundStyle(Theme.text)
                        .accessibilityLabel("Pose name")
                        .accessibilityIdentifier("posePhotoName")
                }
                Button(action: save) {
                    Text("Save and open camera").font(Theme.body(16, weight: .semibold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(Capsule().fill(Color.white))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("posePhotoSave")
            case .nobody:
                message("No one was found in this photograph. Pick one where a whole body, head to feet, is clearly in view.")
            case .tooMany:
                message("Silver can follow up to five people. Pick a photograph with fewer people in it.")
            case .failed:
                message("This photograph couldn't be opened.")
            }
            Button("Cancel", action: onCancel)
                .font(Theme.body(15, weight: .semibold)).foregroundStyle(Theme.champagne)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("posePhotoCancel")
        }
        .padding(16)
        .background(Color(hex: 0x0B0B0B).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .task(id: job.id) { await load() }
    }

    private var preview: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(hex: 0x161616))
                if let image {
                    let size = CGSize(width: image.width, height: image.height)
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    Canvas { context, canvasSize in
                        let rect = PoseGuideOverlay.pictureRect(frame: size, in: canvasSize)
                        func map(_ p: BodyPoint) -> CGPoint { CGPoint(x: rect.minX + p.x * rect.height, y: rect.minY + p.y * rect.height) }
                        for s in people {
                            PoseGuideOverlay.draw(s, in: &context, map: map, unit: rect.height, build: build, style: .photo, off: nil)
                            for p in s.joints.values {
                                let c = map(p)
                                context.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(Theme.champagne))
                            }
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityElement()
        .accessibilityLabel(people.isEmpty ? "Your photograph" : "Your photograph, with the pose of \(people.count == 1 ? "one person" : "\(people.count) people") drawn over it")
    }

    private func message(_ text: String) -> some View {
        Text(text).font(Theme.body(15)).foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 80)
    }

    private func load() async {
        guard let data = try? await job.item.loadTransferable(type: Data.self) else { state = .failed; return }
        let result: (CGImage, [Skeleton])? = await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            // Upright and at most 2048 px: plenty to find a body, and light on memory.
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return (cg, BodyReader.read(cg, orientation: .up))
        }.value
        guard let (cg, found) = result else { state = .failed; return }
        image = cg
        people = found
        if found.isEmpty { state = .nobody }
        else if found.count > 5 { state = .tooMany }
        else {
            name = found.count == 1 ? "My pose" : "Our pose"
            state = .ready
        }
    }

    private func save() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pose = Pose.custom(id: "yours-\(UUID().uuidString)", name: title.isEmpty ? "My pose" : title, people: people) else {
            state = .nobody; return
        }
        Haptics.success()
        onSave(pose)
    }
}
