import Vision
import CoreVideo
import CatureCore

/// On-device scene understanding (Vision). Nothing is uploaded; results only produce suggestions.
enum SceneAnalyzer {
    struct Result {
        var labels: [String: Double]
        var faceCount: Int
    }

    static func analyze(_ buffer: CVPixelBuffer) -> Result {
        let classify = VNClassifyImageRequest()
        let faces = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
        try? handler.perform([classify, faces])
        var labels: [String: Double] = [:]
        for obs in classify.results ?? [] where obs.confidence > 0.2 { labels[obs.identifier] = Double(obs.confidence) }
        return Result(labels: labels, faceCount: faces.results?.count ?? 0)
    }
}
