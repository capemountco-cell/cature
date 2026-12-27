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
    var build: FigureBuild = .women
    /// The rendered figure to show, if the pose has one; drawn in place of the mannequin.
    var art: UIImage? = nil
    var mirrored = false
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
            if let art {
                Self.drawArt(art, in: &context, map: map, unit: rect.height, mirrored: mirrored)
                // Only the limb to move is drawn over the render, in amber.
                for (i, s) in figures.enumerated() {
                    guard i < offLimbs.count, let off = offLimbs[i] else { continue }
                    Self.drawLimb(off, of: s, in: &context, map: map, build: build)
                }
            } else {
                for (i, s) in figures.enumerated() {
                    let off = i < offLimbs.count ? offLimbs[i] : nil
                    Self.draw(s, in: &context, map: map, unit: rect.height, build: build, style: matched ? .matched : .viewfinder, off: off)
                }
            }
        }
        .opacity(art != nil ? (matched ? 0.72 : 0.58) : (matched ? 0.62 : 0.5))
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

    enum Style { case viewfinder, matched, card, photo }

    /// Draws a rendered figure where the pose frame maps, flipped for a mirror view.
    static func drawArt(_ art: UIImage, in context: inout GraphicsContext, map: (BodyPoint) -> CGPoint, unit: CGFloat, mirrored: Bool) {
        let topLeft = map(BodyPoint(0, Pose.renderTop))
        let rect = CGRect(x: topLeft.x, y: topLeft.y, width: unit * CGFloat(Pose.frameWidth),
                          height: unit * CGFloat(Pose.renderHeight))
        var c = context
        if mirrored {
            c.translateBy(x: rect.midX, y: 0); c.scaleBy(x: -1, y: 1); c.translateBy(x: -rect.midX, y: 0)
        }
        c.draw(Image(uiImage: art), in: rect)
    }

    static func drawLimb(_ limb: Limb, of s: Skeleton, in context: inout GraphicsContext, map: (BodyPoint) -> CGPoint, build: FigureBuild) {
        for piece in Mannequin.pieces(s, build: build) where piece.part.limb == limb {
            var path = Path()
            for (i, p) in piece.outline.enumerated() { if i == 0 { path.move(to: map(p)) } else { path.addLine(to: map(p)) } }
            path.closeSubpath()
            context.fill(path, with: .color(Theme.amber.opacity(0.85)))
        }
    }

    /// Draws one figure as a shaded mannequin. `unit` is the picture's height in points.
    static func draw(_ s: Skeleton, in context: inout GraphicsContext, map: (BodyPoint) -> CGPoint, unit: CGFloat,
                     build: FigureBuild, style: Style, off: Limb?) {
        let pieces = Mannequin.pieces(s, build: build)
        guard !pieces.isEmpty else { return }
        let u = CGFloat(Mannequin.unit(s)) * unit
        var minP = CGPoint(x: CGFloat.infinity, y: CGFloat.infinity), maxP = CGPoint(x: -CGFloat.infinity, y: -CGFloat.infinity)
        let paths: [(Mannequin.Part, Path)] = pieces.map { piece in
            var path = Path()
            for (i, p) in piece.outline.enumerated() {
                let q = map(p)
                minP.x = min(minP.x, q.x); minP.y = min(minP.y, q.y); maxP.x = max(maxP.x, q.x); maxP.y = max(maxP.y, q.y)
                if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
            }
            path.closeSubpath()
            return (piece.part, path)
        }
        let (light, dark, edge): (Color, Color, Color) = {
            switch style {
            case .card: return (Color(hex: 0xF6F1EA), Color(hex: 0xC4B9AB), Color(hex: 0x8F8579).opacity(0.6))
            case .viewfinder: return (Color.white, Color(hex: 0xD6D1C9), Color.black.opacity(0.35))
            case .matched: return (Color(hex: 0xF1E7D0), Color(hex: 0xC8B896), Color.black.opacity(0.3))
            case .photo: return (Color.white.opacity(0.75), Color(hex: 0xD6D1C9).opacity(0.75), Color.black.opacity(0.35))
            }
        }()
        // Light from the top left, as in a studio.
        let shading = GraphicsContext.Shading.linearGradient(Gradient(colors: [light, dark]), startPoint: minP, endPoint: maxP)
        let line = StrokeStyle(lineWidth: max(0.6, u * 0.035), lineJoin: .round)
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: .black.opacity(style == .card ? 0.45 : 0.25), radius: style == .card ? 4 : 2, x: 0, y: style == .card ? 3 : 1))
            for (part, path) in paths {
                if let limb = part.limb, limb == off {
                    layer.fill(path, with: .color(Theme.amber))
                } else {
                    layer.fill(path, with: shading)
                }
                layer.stroke(path, with: .color(edge), style: line)
            }
        }
    }
}

/// A small drawing of a pose, for the picker.
/// Rendered figures bundled with the app (made once with an image model from Silver's own pose
/// drawings; see Scripts/pose_renders). Loaded on demand and kept in memory.
enum PoseArt {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(_ pose: Pose, _ build: FigureBuild) -> UIImage? {
        guard pose.hasRender(build) else { return nil }
        let name = "pose-\(pose.id)-\(build.rawValue)"
        if let hit = cache.object(forKey: name as NSString) { return hit }
        guard let path = Bundle.main.path(forResource: name, ofType: "png"), let img = UIImage(contentsOfFile: path) else { return nil }
        cache.setObject(img, forKey: name as NSString)
        return img
    }
}

struct PoseThumbnail: View {
    let pose: Pose
    var build: FigureBuild = .women

    var body: some View {
        Canvas { context, size in
            let h = size.height, w = size.width
            let dx = (w / h - Pose.frameWidth) / 2
            func map(_ p: BodyPoint) -> CGPoint { CGPoint(x: (p.x + dx) * h, y: p.y * h) }
            // A soft floor shadow under the feet.
            let feet = pose.figures(for: build).flatMap { [$0[.leftAnkle], $0[.rightAnkle]] }.compactMap { $0 }
            if let lo = feet.map(\.y).max(), let l = feet.map(\.x).min(), let r = feet.map(\.x).max() {
                let a = map(BodyPoint(l, lo)), b = map(BodyPoint(r, lo))
                let rect = CGRect(x: a.x - h * 0.06, y: a.y + h * 0.01, width: b.x - a.x + h * 0.12, height: h * 0.03)
                context.fill(Path(ellipseIn: rect), with: .color(.black.opacity(0.35)))
            }
            if let art = PoseArt.image(pose, build) {
                PoseGuideOverlay.drawArt(art, in: &context, map: map, unit: h, mirrored: false)
            } else {
                for s in pose.figures {
                    PoseGuideOverlay.draw(s, in: &context, map: map, unit: h, build: build, style: .card, off: nil)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
