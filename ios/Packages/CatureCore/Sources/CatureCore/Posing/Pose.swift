import Foundation

/// A pose to take: one figure per person, and the steps that get you into it.
public struct Pose: Codable, Identifiable, Equatable, Sendable {
    public enum Category: String, Codable, CaseIterable, Sendable {
        case standing, seated, mirror, two, group

        public var title: String {
            switch self {
            case .standing: return "Standing"
            case .seated: return "Seated"
            case .mirror: return "Mirror"
            case .two: return "Two"
            case .group: return "Group"
            }
        }
    }

    public var id: String
    public var name: String
    public var category: Category
    public var steps: [String]
    /// One skeleton per person, left to right, in the 0.75 × 1 portrait frame.
    public var figures: [Skeleton]
    /// Made by the photographer from one of their own pictures.
    public var isCustom: Bool

    public init(id: String, name: String, category: Category, steps: [String], figures: [Skeleton], isCustom: Bool = false) {
        self.id = id; self.name = name; self.category = category; self.steps = steps; self.figures = figures; self.isCustom = isCustom
    }

    public var people: Int { figures.count }

    /// The figures to match for a build. A built-in pose uses the joints read back from its render,
    /// so what is shown and what is matched are the same, when that reading has everyone in it and
    /// agrees with the pose; otherwise the pose's own figures.
    public func figures(for build: FigureBuild) -> [Skeleton] {
        guard !isCustom else { return figures }
        return PoseRenders.accepted["\(id)-\(build.rawValue)"] ?? figures
    }

    /// True when a rendered figure ships with the app for this build.
    public func hasRender(_ build: FigureBuild) -> Bool {
        !isCustom && PoseRenders.art.contains("\(id)-\(build.rawValue)")
    }

    /// Where a rendered figure sits relative to the pose frame: it is 1024×1536, the 3:4 frame fills
    /// its width, so it runs from -0.0625 to 1.0625 of the frame's height.
    public static let renderTop = -0.0625, renderHeight = 1.125

    /// Width of the frame poses are drawn in (portrait 3:4).
    public static let frameWidth = 0.75

    /// Mirrored left to right, for the front camera and mirror selfies.
    public func mirrored() -> Pose {
        var p = self
        p.figures = figures.map { $0.mirrored(around: Pose.frameWidth / 2) }.reversed()
        return p
    }

    /// True when every word of the query appears in the name, the kind or the steps.
    public func matches(_ query: String) -> Bool {
        let words = query.lowercased().split(whereSeparator: { $0.isWhitespace })
        guard !words.isEmpty else { return true }
        let text = ([name, category.title] + steps).joined(separator: " ").lowercased()
        return words.allSatisfy { text.contains($0) }
    }

    /// A pose made from people found in a photograph: each skeleton is kept as it stood, fitted to the frame.
    public static func custom(id: String, name: String, people: [Skeleton]) -> Pose? {
        let usable = people.filter { $0.hipCentre != nil && $0[.neck] != nil }
        guard (1...5).contains(usable.count) else { return nil }
        // Fit the group as a whole so the people keep their places and sizes relative to each other.
        let fitted = fitGroup(usable, width: frameWidth)
        let category: Category = usable.count == 1 ? .standing : (usable.count == 2 ? .two : .group)
        let steps = usable.count == 1 ? ["Match the figure.", "Hold still for a moment."]
                                      : ["Everyone match a figure, left to right.", "Hold still for a moment."]
        return Pose(id: id, name: name, category: category, steps: steps,
                    figures: fitted.sorted { ($0.hipCentre?.x ?? 0) < ($1.hipCentre?.x ?? 0) }, isCustom: true)
    }

    /// Scales and moves several skeletons together so the group fills the frame with a margin.
    static func fitGroup(_ people: [Skeleton], width: Double, margin: Double = 0.06, maxScale: Double = .infinity) -> [Skeleton] {
        let points = people.flatMap { $0.joints.values }
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return people }
        let w = max(maxX - minX, 1e-6), h = max(maxY - minY, 1e-6)
        let s = min((width - 2 * margin) / w, (1 - 2 * margin) / h, maxScale)
        let ox = (width - w * s) / 2 - minX * s
        let oy = (1 - margin) - maxY * s
        return people.map { Skeleton($0.joints.mapValues { BodyPoint($0.x * s + ox, $0.y * s + oy) }) }
    }
}
