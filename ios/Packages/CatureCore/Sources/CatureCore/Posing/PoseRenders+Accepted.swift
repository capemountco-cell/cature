import Foundation

extension PoseRenders {
    /// A reading must match the pose's own figures at least this well to replace them.
    static let agreement = 0.55

    /// Readings that have every person in the pose, enough of each body, and agree with the pose.
    public static let accepted: [String: [Skeleton]] = {
        var out: [String: [Skeleton]] = [:]
        for pose in PoseLibrary.all {
            for build in FigureBuild.allCases {
                let key = "\(pose.id)-\(build.rawValue)"
                guard let reading = skeletons[key], reading.count == pose.figures.count,
                      reading.allSatisfy({ $0.joints.count >= 12 }),
                      let score = PoseMatcher.match(pose: pose.figures, people: reading).score, score >= agreement
                else { continue }
                out[key] = reading
            }
        }
        return out
    }()
}
