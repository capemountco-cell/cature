import SwiftUI
import CatureCore

/// The translucent figure drawn over the viewfinder, like a wooden artist's mannequin. It sits in
/// the same rectangle as the picture (aspect-fit), so a limb in the figure lines up with where
/// that limb should be in the photograph.
struct PoseGuideOverlay: View {
    let figures: [Skeleton]
    /// Per figure, the limb to colour as "move this".
    var offLimbs: [Limb?] = []
    var matched = false
    /// The camera frame's size, to fit the figure to the picture exactly.
    var frameSize: CGSize

    var body: some View {
        Canvas { context, size in
            let rect = Self.pictureRect(frame: frameSize, in: size)
            let aspect = rect.height > 0 ? rect.width / rect.height : 0.75
            // Poses are authored on a 3:4 frame; centre them across a wider or narrower picture.
            let dx = (aspect - Pose.frameWidth) / 2
            func map(_ p: BodyPoint) -> CGPoint {
                CGPoint(x: rect.minX + (p.x + dx) * rect.height, y: rect.minY + p.y * rect.height)
            }
            let body = matched ? Theme.champagne : Color.white
            for (i, s) in figures.enumerated() {
                let off = i < offLimbs.count ? offLimbs[i] : nil
                Self.draw(s, in: &context, map: map, unit: rect.height, body: body, off: off)
            }
        }
        .opacity(matched ? 0.6 : 0.45)
        .animation(.easeOut(duration: 0.2), value: matched)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func pictureRect(frame: CGSize, in size: CGSize) -> CGRect {
        guard frame.width > 0, frame.height > 0 else { return CGRect(origin: .zero, size: size) }
        let scale = min(size.width / frame.width, size.height / frame.height)
        let w = frame.width * scale, h = frame.height * scale
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// Draws one figure. `unit` is the picture's height in points; widths are fractions of it.
    static func draw(_ s: Skeleton, in context: inout GraphicsContext, map: (BodyPoint) -> CGPoint, unit: CGFloat,
                     body: Color, off: Limb?) {
        let size = figureHeight(s)
        let u = unit * size / 8   // one "head" of this figure, in points
        func line(_ a: BodyJoint, _ b: BodyJoint, width: CGFloat, limb: Limb?) {
            guard let p = s[a], let q = s[b] else { return }
            var path = Path(); path.move(to: map(p)); path.addLine(to: map(q))
            let color = (limb != nil && limb == off) ? Theme.amber : body
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        // Torso: a soft quadrilateral from shoulders to hips.
        if let ls = s[.leftShoulder], let rs = s[.rightShoulder], let lh = s[.leftHip], let rh = s[.rightHip] {
            var torso = Path()
            torso.move(to: map(ls)); torso.addLine(to: map(rs)); torso.addLine(to: map(rh)); torso.addLine(to: map(lh)); torso.closeSubpath()
            let color = off == .torso ? Theme.amber : body
            context.fill(torso, with: .color(color))
            context.stroke(torso, with: .color(color), style: StrokeStyle(lineWidth: u * 0.55, lineJoin: .round))
        }
        line(.neck, .head, width: u * 0.35, limb: nil)
        line(.leftShoulder, .leftElbow, width: u * 0.42, limb: .leftUpperArm)
        line(.leftElbow, .leftWrist, width: u * 0.34, limb: .leftForearm)
        line(.rightShoulder, .rightElbow, width: u * 0.42, limb: .rightUpperArm)
        line(.rightElbow, .rightWrist, width: u * 0.34, limb: .rightForearm)
        line(.leftHip, .leftKnee, width: u * 0.58, limb: .leftThigh)
        line(.leftKnee, .leftAnkle, width: u * 0.44, limb: .leftShin)
        line(.rightHip, .rightKnee, width: u * 0.58, limb: .rightThigh)
        line(.rightKnee, .rightAnkle, width: u * 0.44, limb: .rightShin)
        if let head = s[.head] {
            let c = map(head)
            let rect = CGRect(x: c.x - u * 0.42, y: c.y - u * 0.62, width: u * 0.84, height: u * 1.04)
            context.fill(Path(ellipseIn: rect), with: .color(body))
        }
    }

    /// How tall the figure would stand, from its spine (neck to hips is about 2.6 of 8 heads), so
    /// limb widths look right for seated and crouched figures too.
    static func figureHeight(_ s: Skeleton) -> CGFloat {
        guard let n = s[.neck], let h = s.hipCentre else { return 0.8 }
        let spine = hypot(n.x - h.x, n.y - h.y)
        return CGFloat(max(0.15, spine / 2.6 * 8))
    }
}

/// A small drawing of a pose, for the picker.
struct PoseThumbnail: View {
    let pose: Pose

    var body: some View {
        Canvas { context, size in
            let h = size.height, w = size.width
            let dx = (w / h - Pose.frameWidth) / 2
            func map(_ p: BodyPoint) -> CGPoint { CGPoint(x: (p.x + dx) * h, y: p.y * h) }
            for s in pose.figures {
                PoseGuideOverlay.draw(s, in: &context, map: map, unit: h, body: Color(hex: 0xE9E4DA), off: nil)
            }
        }
        .accessibilityHidden(true)
    }
}
