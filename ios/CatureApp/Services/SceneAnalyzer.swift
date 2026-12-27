import Vision
import CoreVideo
import CatureCore

/// On-device scene understanding (Vision). Nothing is uploaded; results only produce suggestions.
enum SceneAnalyzer {
    struct Result {
        var labels: [String: Double]
        var faceCount: Int
        /// How the main face is lit, when there is a face large enough to read.
        var light: PortraitLight.Reading?
    }

    static func analyze(_ buffer: CVPixelBuffer) -> Result {
        let classify = VNClassifyImageRequest()
        let faces = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
        try? handler.perform([classify, faces])
        var labels: [String: Double] = [:]
        for obs in classify.results ?? [] where obs.confidence > 0.2 { labels[obs.identifier] = Double(obs.confidence) }
        let found = faces.results ?? []
        var light: PortraitLight.Reading?
        if (1...3).contains(found.count),
           let main = found.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }),
           main.boundingBox.width >= 0.12,
           let face = face(main, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)),
           let plane = lumaPlane(buffer),
           let sample = PortraitLight.sample(plane, face: face) {
            light = PortraitLight.read(sample)
        }
        return Result(labels: labels, faceCount: found.count, light: light)
    }

    /// The landmarks the light reading needs, in picture coordinates with y running down.
    private static func face(_ obs: VNFaceObservation, width: Int, height: Int) -> PortraitLight.Face? {
        guard let lm = obs.landmarks, let contour = lm.faceContour, let lips = lm.outerLips,
              let crest = lm.noseCrest ?? lm.nose else { return nil }
        let size = CGSize(width: width, height: height)
        func points(_ r: VNFaceLandmarkRegion2D) -> [PortraitLight.Point] {
            r.pointsInImage(imageSize: size).map { PortraitLight.Point(Double($0.x) / Double(width), 1 - Double($0.y) / Double(height)) }
        }
        func centre(_ ps: [PortraitLight.Point]) -> PortraitLight.Point? {
            guard !ps.isEmpty else { return nil }
            return PortraitLight.Point(ps.map(\.x).reduce(0, +) / Double(ps.count), ps.map(\.y).reduce(0, +) / Double(ps.count))
        }
        let eyeA = lm.leftPupil.flatMap { centre(points($0)) } ?? lm.leftEye.flatMap { centre(points($0)) }
        let eyeB = lm.rightPupil.flatMap { centre(points($0)) } ?? lm.rightEye.flatMap { centre(points($0)) }
        guard let a = eyeA, let b = eyeB else { return nil }
        let outline = points(contour)
        guard let noseTip = points(crest).max(by: { $0.y < $1.y }),
              let mouth = centre(points(lips)),
              let chin = outline.max(by: { $0.y < $1.y }),
              let minX = outline.map(\.x).min(), let maxX = outline.map(\.x).max() else { return nil }
        let (left, right) = a.x <= b.x ? (a, b) : (b, a)
        return PortraitLight.Face(leftEye: left, rightEye: right, noseTip: noseTip, mouth: mouth, chin: chin,
                                  leftEdgeX: minX, rightEdgeX: maxX)
    }

    /// The frame's luma (Y) plane, halved until it is at most about 720 pixels wide.
    private static func lumaPlane(_ buffer: CVPixelBuffer) -> PortraitLight.Plane? {
        guard CVPixelBufferGetPlaneCount(buffer) >= 1 else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(buffer, 0), h = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        var step = 1
        while w / step > 720 { step *= 2 }
        let ow = w / step, oh = h / step
        guard ow > 0, oh > 0 else { return nil }
        let src = base.assumingMemoryBound(to: UInt8.self)
        var bytes = [UInt8](repeating: 0, count: ow * oh)
        for y in 0..<oh {
            let line = src + y * step * row
            for x in 0..<ow { bytes[y * ow + x] = line[x * step] }
        }
        return PortraitLight.Plane(width: ow, height: oh, bytes: bytes)
    }
}
