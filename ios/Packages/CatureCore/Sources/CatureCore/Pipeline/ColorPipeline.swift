import Foundation

/// Cature's pointwise colour science: scene-linear Rec.2020 in, display-linear out.
///
/// This is the CPU reference implementation. On device it is evaluated once per node of a 3D
/// lookup table (see `LookLUT`) which the GPU then applies per pixel, so the picture on screen
/// is exactly what these functions - and their unit tests - describe.
///
/// Stage order (numbers refer to Documentation/PhotographicPipeline.md):
///   pre  : exposure gain, chromatic adaptation (white balance)            [linear, `preMatrix`]
///   1    : print balance + inter-layer crosstalk                          [scene-linear]
///   2    : monochrome channel mixing                                      [scene-linear]
///   3    : shadows / highlights / dynamic-range compression               [log exposure]
///   4    : subtractive colour density                                     [scene-linear]
///   5    : sensitometric tone curve, per-channel and hue-preserving mix   [scene -> display]
///   6    : saturation, vibrance, hue bands, skin, tints, grading          [OKLab]
///   7    : whites / blacks / black point, user curves                     [display]
///   8    : gamut compression into the output gamut                        [display]
public extension ResolvedLook {
    /// Output gamut the look is rendered into.
    enum OutputGamut: String, Codable, Sendable { case displayP3, sRGB
        var space: RGBSpace { self == .sRGB ? .sRGB : .displayP3 }
    }

    /// Full reference transform for a scene-linear pixel straight from the RAW decoder.
    func render(_ sceneRGB: Vec3, gamut: OutputGamut = .displayP3) -> Vec3 {
        applyLook(preMatrix * sceneRGB, gamut: gamut)
    }

    /// Stages 1-8, for a pixel that already had `preMatrix` applied.
    func applyLook(_ input: Vec3, gamut: OutputGamut = .displayP3) -> Vec3 {
        let lw = RGBSpace.rec2020.luminanceWeights
        // 1. Print balance and crosstalk.
        var c = (mix1 * input.clamped(0, 1024)).clamped(0, 1024)

        // 2. Monochrome.
        if monoAmount > 0 {
            let v = max(0, monoWeights.dot(c))
            c = Vec3.mix(c, Vec3(v), monoAmount)
        }

        // 3. Dynamic range in log exposure. Gains are applied to all channels equally (colour-ratio preserving).
        var y = lw.dot(c)
        if (shadows != 0 || highlights != 0 || dynamicRange != 0) && y > 1e-6 {
            let l = log2(y / ToneCurve.sceneGrey)
            var g = -dynamicRange * l
            if l < 0 { let w = smoothstep(0, 2.5, -l) * (1 - 0.5 * smoothstep(5, 9, -l)); g += shadows * w }
            else { g += highlights * smoothstep(0, 2.5, l) }
            let k = pow(2, g)
            c = c * k; y *= k
        }

        // 4. Subtractive density: raise colour ratios to a power around the brightest channel.
        if density != 0 {
            let mx = c.smoothMax
            if mx > 1e-6 {
                let e = 1 + density
                c = Vec3(mx * pow(c.x / mx, e), mx * pow(c.y / mx, e), mx * pow(c.z / mx, e))
                y = lw.dot(c)
            }
        }

        // 5. Tone curve.
        let per = Vec3(curveR(c.x), curveG(c.y), curveB(c.z))
        let norm = 0.6 * y + 0.4 * c.smoothMax
        var d: Vec3
        if norm > 1e-6 {
            let black = curveN(0)
            // Scale colour ratios around black so lifted blacks stay neutral.
            let s = (curveN(norm) - black) / norm
            d = Vec3.mix(c * s + black, per, perChannelMix)
        } else {
            d = per
        }

        // 6. Perceptual colour in OKLab.
        var lab = OKLab.fromRec2020(d)
        var L = lab.x
        var chroma = (lab.y * lab.y + lab.z * lab.z).squareRoot()
        var hue = atan2(lab.z, lab.y)
        let chromaWeight = smoothstep(0, 0.04, chroma)
        let hueDeg = hue < 0 ? hue * 180 / .pi + 360 : hue * 180 / .pi
        let skin = ResolvedLook.skinWeight(hueDeg) * chromaWeight

        var sat = saturation
        if vibrance != 0 {
            let lowChroma = 1 - smoothstep(0.02, 0.22, chroma)
            sat *= 1 + vibrance * lowChroma * (1 - 0.5 * skin)
        }
        sat *= 1 - highlightDesat * smoothstep(0.80, 1.0, L)
        var hueShift = hueRotate
        var lumScale = 1.0
        if hasBands {
            let (i0, i1, t) = ResolvedLook.bandWeights(hueDeg)
            let b0 = bands[i0], b1 = bands[i1]
            let protect = 1 - skinProtect * skin
            hueShift += (lerp(b0.hue, b1.hue, t) * .pi / 180) * chromaWeight * protect
            sat *= max(0, 1 + lerp(b0.saturation, b1.saturation, t) * protect)
            lumScale += lerp(b0.luminance, b1.luminance, t) * 0.3 * chromaWeight * protect
        }
        if skin > 0 {
            hueShift += skinHue * skin
            sat *= 1 + skinSat * skin
            lumScale += skinLum * skin
        }
        chroma *= sat
        hue += hueShift
        L *= lumScale
        var a = chroma * cos(hue), b = chroma * sin(hue)

        let Lc = clamp01(L)
        let sw = (1 - Lc) * (1 - Lc), hw = Lc * Lc, mw = 4 * Lc * (1 - Lc)
        a += shadowTint.0 * sw + highlightTint.0 * hw + (overallTint.0 + monoTone.0) * mw
        b += shadowTint.1 * sw + highlightTint.1 * hw + (overallTint.1 + monoTone.1) * mw
        if hasGrade {
            let pivot = 0.5 + gradeBalance * 0.25
            let ws = 1 - smoothstep(0, pivot + 0.15, Lc)
            let wh = smoothstep(pivot - 0.15, 1, Lc)
            let wm = max(0, 1 - ws - wh)
            for (g, w) in [(gradeS, ws), (gradeM, wm), (gradeH, wh)] where !g.isZero {
                let h = g.hue * .pi / 180
                a += cos(h) * g.amount * 0.09 * w
                b += sin(h) * g.amount * 0.09 * w
                L += g.luminance * 0.12 * w
            }
        }
        if midContrast != 0 {
            let u = 2 * Lc - 1
            L += midContrast * (Lc - 0.5) * (1 - u * u)
        }
        lab = Vec3(L, a, b)
        d = OKLab.toRec2020(lab)

        // 7. Display-referred finishing.
        if whites != 0 || blacks != 0 || blackPoint != 0 {
            d = d.map { v0 in
                var v = v0
                let vc = clamp01(v)
                v += whites * vc * vc
                v += blacks * pow(1 - vc, 4)
                if blackPoint > 0 { v = (v - blackPoint) / (1 - blackPoint) } else { v = v - blackPoint * (1 - vc) }
                return v
            }
        }
        if hasCurves {
            func curve(_ v: Double, _ ch: CurveEvaluator) -> Double {
                TransferFunction.sRGBDecode(ch(lumaCurve(clamp01(TransferFunction.sRGBEncode(clamp01(v))))))
            }
            d = Vec3(curve(d.x, redCurve), curve(d.y, greenCurve), curve(d.z, blueCurve))
        }

        // 8. Gamut compression into the output gamut, returned in the Rec.2020 container.
        let space = gamut.space
        var o = RGBSpace.rec2020.matrix(to: space) * d
        let ach = o.maxComponent
        if ach > 1e-6 {
            let thr = 0.85
            o = o.map { v in
                let dist = (ach - v) / ach
                guard dist > thr else { return v }
                let cd = thr + (1 - thr) * tanh((dist - thr) / (1 - thr))
                return ach - cd * ach
            }
        }
        o = o.clamped(0, 1)
        return (space.matrix(to: .rec2020) * o)
    }

    // MARK: Hue helpers

    /// Smooth membership of a hue (degrees) in the skin-tone zone, centred on ~55 degrees in OKLab.
    static func skinWeight(_ hueDeg: Double) -> Double {
        let d = abs(hueDeg - 55)
        return 1 - smoothstep(12, 32, d)
    }

    /// The two hue bands bracketing `hueDeg` and the interpolation factor between them
    /// (a partition of unity, so adjacent bands blend without seams).
    static func bandWeights(_ hueDeg: Double) -> (Int, Int, Double) {
        let bands = HueBand.allCases
        let n = bands.count
        for i in 0..<n {
            let c0 = bands[i].centerDegrees
            var c1 = bands[(i + 1) % n].centerDegrees
            var h = hueDeg
            if c1 < c0 { c1 += 360; if h < c0 { h += 360 } }
            if h >= c0 && h <= c1 { return (i, (i + 1) % n, (h - c0) / (c1 - c0)) }
        }
        return (0, 0, 0)
    }
}

/// Un-renders display-referred pictures back to approximate scene-linear so processed
/// captures and imports can travel through the same film pipeline.
public struct InverseDisplayTransform: Sendable {
    let table: [Double]
    static let count = 2048

    public static let standard = InverseDisplayTransform()

    public init(curve: ToneCurve = ToneCurve(ToneParameters(contrast: 1.15, shoulder: 1.6, toe: 0.2))) {
        var t = [Double](repeating: 0, count: Self.count)
        for i in 0..<Self.count { t[i] = curve.inverse(Double(i) / Double(Self.count - 1) * 0.985) }
        table = t
    }

    public func callAsFunction(_ display: Double) -> Double {
        let f = clamp01(display) * Double(Self.count - 1)
        let i = min(Int(f), Self.count - 2)
        return lerp(table[i], table[i + 1], f - Double(i))
    }

    public func callAsFunction(_ c: Vec3) -> Vec3 { Vec3(self(c.x), self(c.y), self(c.z)) }
}
