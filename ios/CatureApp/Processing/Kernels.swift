import CoreImage

/// Cature's custom Core Image kernels, loaded from the Metal library compiled from
/// `Metal/CatureKernels.ci.metal`.
///
/// The essential develop path (decode -> colour matrix -> shaper -> look LUT) uses only stock
/// Core Image filters. These kernels power the optional texture and optics stages and the
/// fusion merge; if one fails to load that stage is skipped, never the whole render.
enum Kernels {
    static let library: Data? = {
        let bundle = Bundle(for: RenderContext.self)
        guard let url = bundle.url(forResource: "default", withExtension: "metallib") else { return nil }
        return try? Data(contentsOf: url)
    }()

    private static func color(_ name: String) -> CIColorKernel? {
        guard let library else { return nil }
        return try? CIColorKernel(functionName: name, fromMetalLibraryData: library)
    }

    private static func general(_ name: String) -> CIKernel? {
        guard let library else { return nil }
        return try? CIKernel(functionName: name, fromMetalLibraryData: library)
    }

    static let grain = color("catureGrain")
    static let halationSource = color("catureHalationSource")
    static let fuse3 = color("catureFuse3")
    static let fuse2 = color("catureFuse2")
    static let ghostMask = color("catureGhostMask")
    static let vignette = color("catureVignette")
    static let dust = color("catureDust")
    static let lightLeak = color("catureLightLeak")
    static let zebra = color("catureZebra")
    static let addTinted = color("catureAddTinted")
    static let mix = color("catureMix")
    static let chromaticAberration = general("catureChromaticAberration")
    static let focusPeaking = general("catureFocusPeaking")

    /// Name -> loaded, for the diagnostics screen and tests.
    static var status: [(name: String, loaded: Bool)] {
        [("Film grain", grain != nil), ("Halation", halationSource != nil), ("Fusion (3 frames)", fuse3 != nil),
         ("Fusion (2 frames)", fuse2 != nil), ("Ghost detection", ghostMask != nil), ("Vignette", vignette != nil),
         ("Dust & scratches", dust != nil), ("Light leak", lightLeak != nil), ("Zebras", zebra != nil), ("Light compositing", addTinted != nil && mix != nil),
         ("Chromatic aberration", chromaticAberration != nil), ("Focus peaking", focusPeaking != nil)]
    }

    static var allLoaded: Bool { status.allSatisfy(\.loaded) }
}
