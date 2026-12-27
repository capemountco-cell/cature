"""Copies cut/*.png into the app and writes CatureCore's PoseRenders.swift from skeletons.json.
Run from the folder holding cut/ and skeletons.json."""
import json, os, shutil
IOS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
APP = os.path.join(IOS, "CatureApp", "Resources", "Poses")
OUT = os.path.join(IOS, "Packages", "CatureCore", "Sources", "CatureCore", "Posing", "PoseRenders.swift")
os.makedirs(APP, exist_ok=True)
art = sorted(f[:-4] for f in os.listdir("cut") if f.endswith(".png"))
for a in art: shutil.copy(f"cut/{a}.png", os.path.join(APP, f"pose-{a}.png"))
sk = json.load(open("skeletons.json"))
order = ["head","neck","leftShoulder","rightShoulder","leftElbow","rightElbow","leftWrist","rightWrist","leftHip","rightHip","leftKnee","rightKnee","leftAnkle","rightAnkle"]
rows = []
for k in sorted(sk):
    if not sk[k]: continue
    people = ["/".join(f"{j}={s[j][0]:.4f},{s[j][1]:.4f}" for j in order if j in s) for s in sk[k]]
    rows.append(k + " " + " | ".join(people))
open(OUT, "w").write('''import Foundation

/// Rendered figures that ship with the app, and the joints read back from each render (MediaPipe
/// pose landmarks, in pose space). Written by ios/Scripts/pose_renders/write_swift.py; do not edit.
public enum PoseRenders {
    /// "<pose id>-<build>" for every render bundled as pose-<id>-<build>.png.
    public static let art: Set<String> = Set(artList.split(separator: " ").map(String.init))

    /// Joints read from each render, people left to right. A reading may be missing or incomplete.
    public static let skeletons: [String: [Skeleton]] = {
        var out: [String: [Skeleton]] = [:]
        for row in readings.split(separator: "\\n") {
            guard let space = row.firstIndex(of: " ") else { continue }
            let people = row[row.index(after: space)...].split(separator: "|").map { person -> Skeleton in
                var joints: [BodyJoint: BodyPoint] = [:]
                for item in person.split(separator: "/") {
                    let parts = item.trimmingCharacters(in: .whitespaces).split(separator: "=")
                    guard parts.count == 2, let joint = BodyJoint(rawValue: String(parts[0])) else { continue }
                    let xy = parts[1].split(separator: ",").compactMap { Double($0) }
                    if xy.count == 2 { joints[joint] = BodyPoint(xy[0], xy[1]) }
                }
                return Skeleton(joints)
            }
            out[String(row[..<space])] = people
        }
        return out
    }()

    private static let artList = "''' + " ".join(art) + '''"

    private static let readings = """
''' + "\n".join(rows) + '''
"""
}
''')
print(len(art), "art,", len(rows), "readings")
