import Vision
import CoreVideo
import CoreGraphics
import ImageIO
import CatureCore

/// Finds people's bodies in a picture with Apple's on-device Vision body-pose request. Nothing
/// leaves the iPhone. Points come back in pose space: y down, x in the same unit as y, so a
/// portrait 3:4 frame spans x from 0 to 0.75.
enum BodyReader {
    /// Joints Vision reports with less confidence than this are treated as not seen.
    static let minimumConfidence: Float = 0.3

    private static let names: [(VNHumanBodyPoseObservation.JointName, BodyJoint)] = [
        (.nose, .head), (.neck, .neck),
        (.leftShoulder, .leftShoulder), (.rightShoulder, .rightShoulder),
        (.leftElbow, .leftElbow), (.rightElbow, .rightElbow),
        (.leftWrist, .leftWrist), (.rightWrist, .rightWrist),
        (.leftHip, .leftHip), (.rightHip, .rightHip),
        (.leftKnee, .leftKnee), (.rightKnee, .rightKnee),
        (.leftAnkle, .leftAnkle), (.rightAnkle, .rightAnkle),
    ]

    /// People in a live camera frame (already upright, portrait).
    static func read(_ buffer: CVPixelBuffer) -> [Skeleton] {
        let w = Double(CVPixelBufferGetWidth(buffer)), h = Double(CVPixelBufferGetHeight(buffer))
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
        return perform(handler, aspect: h > 0 ? w / h : 0.75)
    }

    /// People in a still photograph, honouring its orientation.
    static func read(_ image: CGImage, orientation: CGImagePropertyOrientation) -> [Skeleton] {
        let rotated: Bool
        switch orientation {
        case .left, .leftMirrored, .right, .rightMirrored: rotated = true
        default: rotated = false
        }
        let w = Double(rotated ? image.height : image.width), h = Double(rotated ? image.width : image.height)
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        return perform(handler, aspect: h > 0 ? w / h : 0.75)
    }

    private static func perform(_ handler: VNImageRequestHandler, aspect: Double) -> [Skeleton] {
        let request = VNDetectHumanBodyPoseRequest()
        do { try handler.perform([request]) } catch { return [] }
        return (request.results ?? []).compactMap { skeleton(from: $0, aspect: aspect) }
    }

    private static func skeleton(from observation: VNHumanBodyPoseObservation, aspect: Double) -> Skeleton? {
        guard let points = try? observation.recognizedPoints(.all) else { return nil }
        var joints: [BodyJoint: BodyPoint] = [:]
        for (name, joint) in names {
            guard let p = points[name], p.confidence >= minimumConfidence else { continue }
            // Vision's origin is the bottom-left corner, in 0...1 of each side.
            joints[joint] = BodyPoint(Double(p.location.x) * aspect, 1 - Double(p.location.y))
        }
        // The nose stands in for the head; lift it to roughly the middle of the head.
        if let nose = joints[.head], let neck = joints[.neck] {
            joints[.head] = BodyPoint(nose.x + (nose.x - neck.x) * 0.25, nose.y + (nose.y - neck.y) * 0.25)
        }
        let s = Skeleton(joints)
        return s.hipCentre != nil && s[.neck] != nil ? s : nil
    }
}
