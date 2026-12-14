import Foundation

/// The four capture modes offered in the camera.
public enum CaptureMode: String, Codable, Sendable, CaseIterable {
    case naturalRAW, cinematicFusion, proRAW, standard

    public var title: String {
        switch self {
        case .naturalRAW: return "Natural RAW"
        case .cinematicFusion: return "Cinematic Fusion"
        case .proRAW: return "ProRAW"
        case .standard: return "Standard"
        }
    }

    public var shortTitle: String {
        switch self {
        case .naturalRAW: return "RAW"
        case .cinematicFusion: return "FUSION"
        case .proRAW: return "PRORAW"
        case .standard: return "STD"
        }
    }

    public var explanation: String {
        switch self {
        case .naturalRAW: return "One frame of Bayer sensor data. No Deep Fusion, no Smart HDR. Developed entirely by Silver."
        case .cinematicFusion: return "A bracket of RAW frames aligned and merged by Silver for cleaner shadows and open highlights."
        case .proRAW: return "Apple ProRAW developed by Silver. The file already contains Apple's multi-frame processing."
        case .standard: return "A fast processed capture (HEIC). Apple's processing is baked in; Silver's look is applied on top."
        }
    }
}

/// What was actually recorded - shown in the viewfinder and stored with the photo.
public enum CaptureFormat: String, Codable, Sendable {
    case bayerRAW, bracketedRAW, proRAW, processedHEIC, imported

    public var badge: String {
        switch self {
        case .bayerRAW: return "RAW"
        case .bracketedRAW: return "RAW ×3"
        case .proRAW: return "PRORAW"
        case .processedHEIC: return "HEIC"
        case .imported: return "IMPORT"
        }
    }

    public var isRAW: Bool { self == .bayerRAW || self == .bracketedRAW || self == .proRAW }

    /// Honest description of how much of the picture Apple's pipeline had already decided.
    public var provenance: String {
        switch self {
        case .bayerRAW: return "Single-frame sensor RAW. Demosaiced by the system RAW decoder; colour, tone and texture by Silver."
        case .bracketedRAW: return "Bracketed sensor RAW frames merged by Silver's fusion engine."
        case .proRAW: return "Apple ProRAW: linear DNG that already includes Apple's multi-frame fusion and noise reduction."
        case .processedHEIC: return "Processed capture: Apple's tone mapping and sharpening are baked in before Silver's look."
        case .imported: return "Imported file."
        }
    }
}

/// Hardware facts for the selected camera, gathered by the device capability manager.
public struct CameraCapabilities: Codable, Equatable, Sendable {
    public var supportsBayerRAW: Bool
    public var supportsProRAW: Bool
    public var maxBracketedFrames: Int
    public var supportsManualExposure: Bool
    public var supportsManualFocus: Bool
    public var supportsManualWhiteBalance: Bool
    public var hasFlash: Bool
    public var minISO: Double, maxISO: Double
    public var minShutter: Double, maxShutter: Double
    public var minExposureBias: Double, maxExposureBias: Double

    public init(supportsBayerRAW: Bool = false, supportsProRAW: Bool = false, maxBracketedFrames: Int = 0,
                supportsManualExposure: Bool = false, supportsManualFocus: Bool = false, supportsManualWhiteBalance: Bool = false,
                hasFlash: Bool = false, minISO: Double = 50, maxISO: Double = 1600, minShutter: Double = 1.0 / 8000, maxShutter: Double = 1,
                minExposureBias: Double = -8, maxExposureBias: Double = 8) {
        self.supportsBayerRAW = supportsBayerRAW; self.supportsProRAW = supportsProRAW; self.maxBracketedFrames = maxBracketedFrames
        self.supportsManualExposure = supportsManualExposure; self.supportsManualFocus = supportsManualFocus
        self.supportsManualWhiteBalance = supportsManualWhiteBalance; self.hasFlash = hasFlash
        self.minISO = minISO; self.maxISO = maxISO; self.minShutter = minShutter; self.maxShutter = maxShutter
        self.minExposureBias = minExposureBias; self.maxExposureBias = maxExposureBias
    }
}

public struct CapturePlan: Equatable, Sendable {
    public var format: CaptureFormat
    public var bracketBiases: [Double]
    /// Set when the requested mode could not be honoured, so the UI can say why.
    public var fallbackReason: String?

    public init(format: CaptureFormat, bracketBiases: [Double], fallbackReason: String? = nil) {
        self.format = format
        self.bracketBiases = bracketBiases
        self.fallbackReason = fallbackReason
    }
}

public enum CapturePlanner {
    /// The modes this camera can really shoot, in menu order. Standard always works.
    public static func availableModes(capabilities c: CameraCapabilities) -> [CaptureMode] {
        CaptureMode.allCases.filter { mode in
            switch mode {
            case .standard: return true
            case .naturalRAW: return c.supportsBayerRAW || c.supportsProRAW
            case .cinematicFusion: return c.supportsBayerRAW && c.maxBracketedFrames >= 2
            case .proRAW: return c.supportsProRAW
            }
        }
    }

    /// The mode to shoot with when `requested` may not exist on this camera: the request itself
    /// if it works, otherwise single-frame RAW, otherwise Standard.
    public static func usableMode(_ requested: CaptureMode, capabilities c: CameraCapabilities) -> CaptureMode {
        let available = availableModes(capabilities: c)
        if available.contains(requested) { return requested }
        return available.contains(.naturalRAW) ? .naturalRAW : .standard
    }

    /// Chooses the real capture format for a requested mode on the current hardware.
    /// The camera never pretends: if RAW is unavailable the plan says so.
    public static func plan(mode: CaptureMode, capabilities c: CameraCapabilities, flashOn: Bool = false,
                            lowLight: Bool = false, subjectMoving: Bool = false, thermalConstrained: Bool = false) -> CapturePlan {
        func single(_ reason: String?) -> CapturePlan {
            if c.supportsBayerRAW { return CapturePlan(format: .bayerRAW, bracketBiases: [0], fallbackReason: reason) }
            if c.supportsProRAW {
                return CapturePlan(format: .proRAW, bracketBiases: [0], fallbackReason: reason ?? "This camera has no Bayer RAW; using ProRAW.")
            }
            return CapturePlan(format: .processedHEIC, bracketBiases: [0], fallbackReason: reason ?? "RAW capture isn't available on this camera.")
        }
        switch mode {
        case .standard:
            return CapturePlan(format: .processedHEIC, bracketBiases: [0], fallbackReason: nil)
        case .proRAW:
            if c.supportsProRAW { return CapturePlan(format: .proRAW, bracketBiases: [0], fallbackReason: nil) }
            return single("ProRAW isn't available on this camera.")
        case .naturalRAW:
            return single(nil)
        case .cinematicFusion:
            guard c.supportsBayerRAW else { return single("Fusion needs Bayer RAW, which this camera doesn't provide.") }
            guard c.maxBracketedFrames >= 2 else { return single("This camera can't capture RAW brackets.") }
            if flashOn { return single("Fusion is off while the flash is on.") }
            if subjectMoving { return single("Subject is moving: single frame used.") }
            if thermalConstrained { return single("Device is warm: single frame used.") }
            let n = min(c.maxBracketedFrames, 3)
            return CapturePlan(format: .bracketedRAW, bracketBiases: FusionMath.bracketBiases(count: n, lowLight: lowLight), fallbackReason: nil)
        }
    }
}

public enum ExposureMath {
    public static let shutterStops: [Double] = [
        1.0 / 8000, 1.0 / 4000, 1.0 / 2000, 1.0 / 1000, 1.0 / 500, 1.0 / 250, 1.0 / 125, 1.0 / 60, 1.0 / 30, 1.0 / 15, 1.0 / 8, 1.0 / 4, 1.0 / 2, 1,
    ]

    public static func shutterLabel(_ seconds: Double) -> String {
        guard seconds > 0 else { return "-" }
        if seconds >= 0.4 { return seconds >= 10 ? String(format: "%.0f\"", seconds) : String(format: "%.1f\"", seconds) }
        return "1/\(Int((1 / seconds).rounded()))"
    }

    /// Exposure value at ISO 100 for an aperture, shutter and ISO.
    public static func ev100(aperture: Double, shutter: Double, iso: Double) -> Double {
        log2(aperture * aperture / shutter) - log2(iso / 100)
    }

    /// Maps a 0...1 slider position onto a logarithmic range (used for ISO and shutter dials).
    public static func logValue(_ t: Double, min lo: Double, max hi: Double) -> Double { lo * pow(hi / lo, clamp01(t)) }
    public static func logPosition(_ v: Double, min lo: Double, max hi: Double) -> Double {
        guard hi > lo, v > 0 else { return 0 }
        return clamp01(log(v / lo) / log(hi / lo))
    }

    public static func kelvinLabel(_ k: Double) -> String { "\(Int((k / 50).rounded()) * 50)K" }
}
