import Foundation

/// RGB colour spaces used by the engine, all with a D65 white point.
///
/// The working space is scene-linear ITU-R BT.2020: wide enough to hold nearly all
/// camera-native colour with positive components, and directly available as a Core Image
/// working space on iOS (`CGColorSpace.extendedLinearITUR_2020`).
public enum RGBSpace: String, Codable, Sendable, CaseIterable {
    case sRGB, displayP3, rec2020

    /// CIE xy chromaticities of the primaries.
    var primaries: (r: (Double, Double), g: (Double, Double), b: (Double, Double)) {
        switch self {
        case .sRGB: return ((0.64, 0.33), (0.30, 0.60), (0.15, 0.06))
        case .displayP3: return ((0.680, 0.320), (0.265, 0.690), (0.150, 0.060))
        case .rec2020: return ((0.708, 0.292), (0.170, 0.797), (0.131, 0.046))
        }
    }

    /// RGB -> CIE XYZ (D65), derived from the primaries rather than hard-coded.
    public var toXYZ: Mat3 { Self.cacheToXYZ[self]! }
    public var fromXYZ: Mat3 { Self.cacheFromXYZ[self]! }

    /// Relative luminance weights (the Y row of `toXYZ`).
    public var luminanceWeights: Vec3 { let m = toXYZ.m; return Vec3(m[3], m[4], m[5]) }

    public func matrix(to other: RGBSpace) -> Mat3 { other.fromXYZ * toXYZ }

    private static let cacheToXYZ: [RGBSpace: Mat3] = Dictionary(uniqueKeysWithValues: RGBSpace.allCases.map { ($0, $0.computeToXYZ()) })
    private static let cacheFromXYZ: [RGBSpace: Mat3] = cacheToXYZ.mapValues { $0.inverse }

    private func computeToXYZ() -> Mat3 {
        func xyz(_ c: (Double, Double)) -> Vec3 { Vec3(c.0 / c.1, 1, (1 - c.0 - c.1) / c.1) }
        let p = primaries
        let r = xyz(p.r), g = xyz(p.g), b = xyz(p.b)
        let m = Mat3([r.x, g.x, b.x, r.y, g.y, b.y, r.z, g.z, b.z])
        let s = m.inverse * Illuminant.d65XYZ
        return Mat3([r.x * s.x, g.x * s.y, b.x * s.z, r.y * s.x, g.y * s.y, b.y * s.z, r.z * s.x, g.z * s.y, b.z * s.z])
    }
}

public enum Illuminant {
    public static let d65xy = (x: 0.3127, y: 0.3290)
    public static let d65XYZ = xyToXYZ(x: 0.3127, y: 0.3290)

    public static func xyToXYZ(x: Double, y: Double) -> Vec3 { Vec3(x / y, 1, (1 - x - y) / y) }

    /// Chromaticity of a light source with a correlated colour temperature and a Duv offset.
    ///
    /// Uses Krystek's rational approximation of the Planckian locus in CIE 1960 UCS
    /// (accurate to ~1e-4 between 1000 K and 15000 K). `greenShift` moves the light off the
    /// locus: positive values are greener (above the locus), in steps of 1/3000 Duv.
    public static func chromaticity(kelvin: Double, greenShift: Double = 0) -> (x: Double, y: Double) {
        let t = clampD(kelvin, 1500, 15000)
        func uv(_ t: Double) -> (Double, Double) {
            let u = (0.860117757 + 1.54118254e-4 * t + 1.28641212e-7 * t * t) / (1 + 8.42420235e-4 * t + 7.08145163e-7 * t * t)
            let v = (0.317398726 + 4.22806245e-5 * t + 4.20481691e-8 * t * t) / (1 - 2.89741816e-5 * t + 1.61456053e-7 * t * t)
            return (u, v)
        }
        var (u, v) = uv(t)
        if greenShift != 0 {
            let (u2, v2) = uv(t + 10)
            var du = u2 - u, dv = v2 - v
            let len = (du * du + dv * dv).squareRoot()
            du /= len; dv /= len
            // Tangent points towards blue (-u); the normal (dv, -du) therefore points up, towards green.
            let duv = greenShift / 3000.0
            u += dv * duv
            v += -du * duv
        }
        let d = 2 * u - 8 * v + 4
        return (3 * u / d, 2 * v / d)
    }
}

/// Bradford chromatic adaptation.
public enum ChromaticAdaptation {
    static let bradford = Mat3([0.8951, 0.2664, -0.1614, -0.7502, 1.7135, 0.0367, 0.0389, -0.0685, 1.0296])

    /// XYZ adaptation matrix mapping colours seen under `source` white to `destination` white.
    public static func matrix(fromWhite source: Vec3, toWhite destination: Vec3) -> Mat3 {
        let s = bradford * source, d = bradford * destination
        return bradford.inverse * Mat3.diagonal(d / s) * bradford
    }

    /// Adaptation expressed directly in an RGB space.
    ///
    /// `sceneKelvin` is the light the photographer says the scene was lit by, relative to a decode
    /// that was balanced for `referenceKelvin`. A higher value *warms* the picture and a positive
    /// `tint` adds magenta - the photographic convention. Equal scene and reference is the identity.
    public static func rgbMatrix(sceneKelvin: Double, tint: Double, referenceKelvin: Double = 6504, in space: RGBSpace) -> Mat3 {
        if abs(sceneKelvin - referenceKelvin) < 1e-9 && tint == 0 { return .identity }
        let c = Illuminant.chromaticity(kelvin: sceneKelvin, greenShift: tint)
        let r = Illuminant.chromaticity(kelvin: referenceKelvin)
        let cat = matrix(fromWhite: Illuminant.xyToXYZ(x: c.x, y: c.y), toWhite: Illuminant.xyToXYZ(x: r.x, y: r.y))
        return space.fromXYZ * cat * space.toXYZ
    }
}

public enum TransferFunction {
    @inlinable public static func sRGBEncode(_ v: Double) -> Double {
        let a = abs(v)
        let e = a <= 0.0031308 ? 12.92 * a : 1.055 * pow(a, 1 / 2.4) - 0.055
        return v < 0 ? -e : e
    }
    @inlinable public static func sRGBDecode(_ v: Double) -> Double {
        let a = abs(v)
        let e = a <= 0.04045 ? a / 12.92 : pow((a + 0.055) / 1.055, 2.4)
        return v < 0 ? -e : e
    }
}

/// Björn Ottosson's OKLab, parameterised here for linear Rec.2020 input so perceptual
/// operations (saturation, hue bands, grading) happen without leaving the working gamut.
public enum OKLab {
    static let xyzToLMS = Mat3([0.8189330101, 0.3618667424, -0.1288597137,
                                0.0329845436, 0.9293118715, 0.0361456387,
                                0.0482003018, 0.2643662691, 0.6338517070])
    static let lmsToLab = Mat3([0.2104542553, 0.7936177850, -0.0040720403,
                                1.9779984951, -2.4285922050, 0.4505937099,
                                0.0259040371, 0.7827717662, -0.8086758033])
    /// Rows are normalised so that RGB white maps to LMS (1, 1, 1) exactly; neutrals then have
    /// a = b = 0 to machine precision and can never pick up a cast from chroma operations.
    static let rec2020ToLMS: Mat3 = {
        let m = (xyzToLMS * RGBSpace.rec2020.toXYZ).m
        var o = m
        for r in 0..<3 { let s = m[r * 3] + m[r * 3 + 1] + m[r * 3 + 2]; for c in 0..<3 { o[r * 3 + c] = m[r * 3 + c] / s } }
        return Mat3(o)
    }()
    static let lmsToRec2020 = rec2020ToLMS.inverse
    static let labToLMS = lmsToLab.inverse

    @inlinable static func cbrtSigned(_ v: Double) -> Double { v < 0 ? -Foundation.cbrt(-v) : Foundation.cbrt(v) }

    public static func fromRec2020(_ rgb: Vec3) -> Vec3 {
        let lms = rec2020ToLMS * rgb
        return lmsToLab * Vec3(cbrtSigned(lms.x), cbrtSigned(lms.y), cbrtSigned(lms.z))
    }

    public static func toRec2020(_ lab: Vec3) -> Vec3 {
        let l = labToLMS * lab
        return lmsToRec2020 * Vec3(l.x * l.x * l.x, l.y * l.y * l.y, l.z * l.z * l.z)
    }
}
