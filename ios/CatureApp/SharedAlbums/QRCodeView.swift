import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// A QR code drawn crisply on a white card with the quiet zone scanners need.
struct QRCodeView: View {
    let text: String

    init(text: String) { self.text = text }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.08).fill(Color.white)
                if let image = QRCodeView.make(text) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .aspectRatio(1, contentMode: .fit)
                        .padding(side * 0.09)
                } else {
                    Image(systemName: "qrcode").font(.system(size: side * 0.3)).foregroundStyle(.gray)
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("QR code")
        .accessibilityAddTraits(.isImage)
    }

    private static let context = CIContext()

    static func make(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        // Integer upscale keeps module edges sharp at any display size.
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
