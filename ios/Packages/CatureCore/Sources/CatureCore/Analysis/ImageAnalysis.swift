import Foundation

/// Histogram of display-encoded 8-bit samples (BGRA or RGBA, the layout is given by offsets).
public struct Histogram: Equatable, Sendable {
    public static let bins = 64
    public var red: [Int], green: [Int], blue: [Int], luma: [Int]
    public var sampleCount: Int

    public init() {
        red = Array(repeating: 0, count: Self.bins); green = red; blue = red; luma = red; sampleCount = 0
    }

    public init(bytes: UnsafeBufferPointer<UInt8>, width: Int, height: Int, bytesPerRow: Int,
                redOffset: Int = 2, greenOffset: Int = 1, blueOffset: Int = 0, step: Int = 1) {
        self.init()
        let shift = 2 // 256 -> 64 bins
        var y = 0
        while y < height {
            var x = 0
            let row = y * bytesPerRow
            while x < width {
                let o = row + x * 4
                let r = Int(bytes[o + redOffset]), g = Int(bytes[o + greenOffset]), b = Int(bytes[o + blueOffset])
                red[r >> shift] += 1; green[g >> shift] += 1; blue[b >> shift] += 1
                luma[((r * 54 + g * 183 + b * 19) >> 8) >> shift] += 1
                sampleCount += 1
                x += step
            }
            y += step
        }
    }

    public func fraction(_ range: ClosedRange<Int>, of channel: [Int]? = nil) -> Double {
        guard sampleCount > 0 else { return 0 }
        let c = channel ?? luma
        return Double(range.reduce(0) { $0 + c[$1] }) / Double(sampleCount)
    }

    /// Share of pixels in the top bin of any channel (blown highlights).
    public var highlightClipping: Double {
        guard sampleCount > 0 else { return 0 }
        return Double(max(red[Self.bins - 1], green[Self.bins - 1], blue[Self.bins - 1])) / Double(sampleCount)
    }
    public var shadowClipping: Double { fraction(0...0) }

    public var meanLuma: Double {
        guard sampleCount > 0 else { return 0 }
        var s = 0.0
        for (i, c) in luma.enumerated() { s += (Double(i) + 0.5) / Double(Self.bins) * Double(c) }
        return s / Double(sampleCount)
    }

    public func percentile(_ p: Double) -> Double {
        guard sampleCount > 0 else { return 0 }
        let target = Int(Double(sampleCount) * clamp01(p))
        var acc = 0
        for (i, c) in luma.enumerated() { acc += c; if acc >= target { return (Double(i) + 0.5) / Double(Self.bins) } }
        return 1
    }
}

/// What the scene looks like, from on-device classification plus image statistics.
public enum SceneKind: String, Codable, Sendable, CaseIterable {
    case portrait, landscape, architecture, food, street, night, goldenHour, tungstenInterior, highContrast, backlit, general

    public var title: String {
        switch self {
        case .portrait: return "Portrait"
        case .landscape: return "Landscape"
        case .architecture: return "Architecture"
        case .food: return "Food"
        case .street: return "Street"
        case .night: return "Night"
        case .goldenHour: return "Golden hour"
        case .tungstenInterior: return "Tungsten interior"
        case .highContrast: return "High contrast"
        case .backlit: return "Backlit"
        case .general: return "General"
        }
    }
}

public struct ExposureAdvice: Equatable, Sendable {
    /// Suggested exposure-compensation change in stops (0 = leave it).
    public var biasDelta: Double
    public var message: String?
    public var suggestFusion: Bool

    public init(biasDelta: Double, message: String?, suggestFusion: Bool) {
        self.biasDelta = biasDelta
        self.message = message
        self.suggestFusion = suggestFusion
    }
}

/// Decides when the automatic look may change. A new scene has to be seen on
/// `confirmations` consecutive readings before it replaces the current one, so the
/// viewfinder does not flicker between films as the camera pans.
public struct AutoLookSelector: Equatable, Sendable {
    public private(set) var stable: SceneKind?
    private var candidate: SceneKind?
    private var streak = 0
    public let confirmations: Int

    public init(confirmations: Int = 2) { self.confirmations = max(1, confirmations) }

    /// Feeds one scene reading. Returns the scene to act on when it has just become stable, otherwise nil.
    public mutating func update(_ scene: SceneKind) -> SceneKind? {
        if scene == stable { candidate = nil; streak = 0; return nil }
        if scene == candidate { streak += 1 } else { candidate = scene; streak = 1 }
        // The very first reading is accepted at once so the camera opens with a fitting look.
        guard stable == nil || streak >= confirmations else { return nil }
        stable = scene; candidate = nil; streak = 0
        return scene
    }

    public mutating func reset() { stable = nil; candidate = nil; streak = 0 }
}

public enum SceneIntelligence {
    /// Suggests exposure compensation from the live histogram. Deliberately conservative:
    /// it protects highlights first (they cannot be recovered) and never chases a "bright" average.
    public static func exposureAdvice(histogram h: Histogram, iso: Double, shutterSeconds: Double) -> ExposureAdvice {
        guard h.sampleCount > 0 else { return ExposureAdvice(biasDelta: 0, message: nil, suggestFusion: false) }
        let clipped = h.highlightClipping
        let dark = h.fraction(0...5)
        let wideRange = clipped > 0.02 && dark > 0.25
        if clipped > 0.05 {
            let delta = clipped > 0.15 ? -1.0 : -0.5
            return ExposureAdvice(biasDelta: delta, message: "Highlights are clipping. Try \(delta) EV.", suggestFusion: wideRange)
        }
        if h.percentile(0.99) < 0.45 && h.meanLuma < 0.18 {
            return ExposureAdvice(biasDelta: 0.5, message: "The frame is underexposed. Try +0.5 EV.", suggestFusion: false)
        }
        if shutterSeconds > 1.0 / 30 && iso >= 800 {
            return ExposureAdvice(biasDelta: 0, message: "Slow shutter: hold steady or use Cinematic Fusion.", suggestFusion: true)
        }
        return ExposureAdvice(biasDelta: 0, message: nil, suggestFusion: wideRange)
    }

    /// Light falling on the scene as EV at ISO 100, from the camera's own exposure. Independent of how
    /// bright the camera made the picture: about 15 in sun, 7 in a lit room, 3 on a lit street at
    /// night and 0 or below in a dark room. `bias` is the exposure compensation in force.
    public static func sceneEV100(iso: Double, shutterSeconds: Double, aperture: Double, bias: Double = 0) -> Double? {
        guard iso > 0, shutterSeconds > 0, aperture > 0 else { return nil }
        return log2(aperture * aperture / shutterSeconds) - log2(iso / 100) + bias
    }

    /// Scene EV below which a scene is treated as night however bright the camera rendered it.
    public static let nightEV: Double = 4.5
    /// Scene EV below which warm light reads as a lamp-lit interior.
    public static let interiorEV: Double = 7.5

    /// Combines classifier labels (identifier -> confidence) with image statistics into one scene kind.
    /// `sceneEV` (from `sceneEV100`) is the most reliable night signal: phones brighten night scenes,
    /// so the picture alone often looks like dusk. Without it (imports) the picture's statistics decide.
    public static func classify(labels: [String: Double], faceCount: Int, histogram h: Histogram,
                                colorTemperature: Double?, hourOfDay: Int?, sceneEV: Double? = nil) -> SceneKind {
        func score(_ keys: [String]) -> Double { keys.reduce(0) { max($0, labels[$1] ?? 0) } }
        let darkPicture = h.sampleCount > 0 && h.meanLuma < 0.16 && h.fraction(0...8) > 0.5
        let dark: Bool
        if let ev = sceneEV { dark = ev < nightEV || (ev < interiorEV && darkPicture) } else { dark = darkPicture }
        if faceCount > 0 && faceCount <= 3 { return .portrait }
        if score(["food", "meal", "dish", "dessert", "drink", "fruit", "vegetable"]) > 0.5 { return .food }
        if dark { return .night }
        let dimLight = sceneEV.map { $0 < interiorEV } ?? (h.meanLuma < 0.3)
        if let k = colorTemperature, k < 3600, score(["indoor", "interior_room", "restaurant", "bar"]) > 0.3 || dimLight { return .tungstenInterior }
        if h.sampleCount > 0 && h.highlightClipping > 0.04 && h.fraction(0...6) > 0.35 {
            return faceCount > 0 ? .backlit : .highContrast
        }
        if let hr = hourOfDay, score(["outdoor", "sky", "sunset_sunrise", "sun"]) > 0.4, (hr >= 17 && hr <= 20) || (hr >= 5 && hr <= 7),
           (colorTemperature ?? 5500) < 4800 { return .goldenHour }
        if score(["sunset_sunrise"]) > 0.6 { return .goldenHour }
        if score(["building", "architecture", "skyscraper", "bridge", "structure"]) > 0.5 { return .architecture }
        if score(["street", "road", "crosswalk", "sidewalk", "city", "cityscape", "people", "crowd"]) > 0.5 { return .street }
        if score(["landscape", "mountain", "beach", "forest", "sky", "ocean", "nature", "outdoor", "field", "land"]) > 0.5 { return .landscape }
        return .general
    }

    /// Profile suggestions for a scene. The user's own favourites that suit the scene are ranked first.
    /// These are only ever offered - Cature never switches the look on its own.
    public static func recommendedProfiles(for scene: SceneKind, favorites: [String] = [], usage: [String: Int] = [:]) -> [String] {
        let base: [String]
        switch scene {
        case .portrait: base = ["neg.portrait400", "cature.softportrait", "neg.portrait160", "cature.original"]
        case .landscape: base = ["neg.vivid100", "cine.50d", "cature.california", "cature.natural"]
        case .architecture: base = ["cature.editorial", "cature.urbanchrome", "bw.fine100", "cine.50d"]
        case .food: base = ["cature.natural", "neg.amber200", "cature.editorial", "neg.portrait400"]
        case .street: base = ["cature.moodystreet", "bw.press400", "neg.max400", "cine.250d"]
        case .night: base = ["cine.night800t", "cature.midnight", "cature.afterhours", "cine.500t"]
        case .goldenHour: base = ["cature.goldenhour", "cature.summerglow", "neg.amber200", "cature.warmcinema"]
        case .tungstenInterior: base = ["cine.500t", "cine.tungsten", "neg.portrait800", "cine.200t"]
        case .highContrast: base = ["neg.portrait400", "cine.250d", "bw.reportage400", "cature.original"]
        case .backlit: base = ["cature.summerglow", "neg.pastel400", "cature.dreamscape", "neg.portrait400"]
        case .general: base = ["cature.original", "neg.portrait400", "cine.250d", "cature.natural"]
        }
        let favs = Set(favorites)
        return base.enumerated().sorted { a, b in
            let fa = favs.contains(a.element), fb = favs.contains(b.element)
            if fa != fb { return fa }
            let ua = usage[a.element] ?? 0, ub = usage[b.element] ?? 0
            if ua != ub { return ua > ub }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// Variance-of-Laplacian style sharpness on an 8-bit luma plane; low values indicate blur.
    public static func sharpness(luma: [UInt8], width: Int, height: Int) -> Double {
        guard width > 2, height > 2, luma.count >= width * height else { return 0 }
        var sum = 0.0, sumSq = 0.0, n = 0.0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width + x
                let v = Double(4 * Int(luma[i]) - Int(luma[i - 1]) - Int(luma[i + 1]) - Int(luma[i - width]) - Int(luma[i + width]))
                sum += v; sumSq += v * v; n += 1
            }
        }
        let mean = sum / n
        return sumSq / n - mean * mean
    }

    /// 64-bit difference hash of an 9x8 luma thumbnail; near-duplicates differ in only a few bits.
    public static func differenceHash(luma9x8: [UInt8]) -> UInt64 {
        guard luma9x8.count >= 72 else { return 0 }
        var h: UInt64 = 0
        for y in 0..<8 { for x in 0..<8 where luma9x8[y * 9 + x] > luma9x8[y * 9 + x + 1] { h |= 1 << UInt64(y * 8 + x) } }
        return h
    }

    public static func hammingDistance(_ a: UInt64, _ b: UInt64) -> Int { (a ^ b).nonzeroBitCount }
}
