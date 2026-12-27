import XCTest
@testable import CatureCore

final class ColorScienceTests: XCTestCase {
    let grey = Vec3(0.18)

    func testRGBToXYZMatricesMatchPublishedValues() {
        let m = RGBSpace.sRGB.toXYZ.m
        XCTAssertEqual(m[0], 0.4124, accuracy: 5e-4); XCTAssertEqual(m[4], 0.7152, accuracy: 5e-4); XCTAssertEqual(m[8], 0.9505, accuracy: 5e-4)
        let w = RGBSpace.rec2020.luminanceWeights
        XCTAssertEqual(w.x, 0.2627, accuracy: 5e-4); XCTAssertEqual(w.y, 0.6780, accuracy: 5e-4); XCTAssertEqual(w.z, 0.0593, accuracy: 5e-4)
    }

    func testGamutRoundTrip() {
        let c = Vec3(0.3, 0.6, 0.1)
        let back = RGBSpace.rec2020.matrix(to: .sRGB) * (RGBSpace.sRGB.matrix(to: .rec2020) * c)
        XCTAssertEqual(back.x, c.x, accuracy: 1e-9); XCTAssertEqual(back.y, c.y, accuracy: 1e-9); XCTAssertEqual(back.z, c.z, accuracy: 1e-9)
    }

    func testPlanckianLocus() {
        let d65 = Illuminant.chromaticity(kelvin: 6504)
        XCTAssertEqual(d65.x, 0.3127, accuracy: 0.004); XCTAssertEqual(d65.y, 0.3290, accuracy: 0.006)
        let a = Illuminant.chromaticity(kelvin: 2856)
        XCTAssertEqual(a.x, 0.4476, accuracy: 0.004); XCTAssertEqual(a.y, 0.4074, accuracy: 0.004)
        XCTAssertGreaterThan(Illuminant.chromaticity(kelvin: 5000, greenShift: 20).y, Illuminant.chromaticity(kelvin: 5000).y)
    }

    func testWhiteBalanceDirection() {
        var e = EditParameters(); e.temperature = 50
        let warm = ResolvedLook(profile: .neutral, edits: e).preMatrix * grey
        XCTAssertGreaterThan(warm.x, warm.z, "positive temperature must warm the image")
        e.temperature = 0; e.tint = 50
        let magenta = ResolvedLook(profile: .neutral, edits: e).preMatrix * grey
        XCTAssertLessThan(magenta.y, (magenta.x + magenta.z) / 2, "positive tint must add magenta")
        // White balance must not change exposure.
        XCTAssertEqual(RGBSpace.rec2020.luminanceWeights.dot(warm), 0.18, accuracy: 1e-6)
    }

    func testOKLabRoundTripAndWhite() {
        let c = Vec3(0.2, 0.5, 0.7)
        let back = OKLab.toRec2020(OKLab.fromRec2020(c))
        XCTAssertEqual(back.x, c.x, accuracy: 1e-7); XCTAssertEqual(back.y, c.y, accuracy: 1e-7); XCTAssertEqual(back.z, c.z, accuracy: 1e-7)
        let white = OKLab.fromRec2020(Vec3(1))
        XCTAssertEqual(white.x, 1, accuracy: 2e-3); XCTAssertEqual(white.y, 0, accuracy: 2e-3); XCTAssertEqual(white.z, 0, accuracy: 2e-3)
    }

    func testHueBandCentresMatchOKLabHues() {
        func hue(_ srgb: Vec3) -> Double {
            let lab = OKLab.fromRec2020(RGBSpace.sRGB.matrix(to: .rec2020) * srgb)
            let h = atan2(lab.z, lab.y) * 180 / .pi
            return h < 0 ? h + 360 : h
        }
        XCTAssertEqual(hue(Vec3(1, 0, 0)), HueBand.red.centerDegrees, accuracy: 4)
        XCTAssertEqual(hue(Vec3(1, 1, 0)), HueBand.yellow.centerDegrees, accuracy: 6)
        XCTAssertEqual(hue(Vec3(0, 1, 0)), HueBand.green.centerDegrees, accuracy: 4)
        XCTAssertEqual(hue(Vec3(0, 1, 1)), HueBand.aqua.centerDegrees, accuracy: 4)
        XCTAssertEqual(hue(Vec3(0, 0, 1)), HueBand.blue.centerDegrees, accuracy: 4)
        XCTAssertEqual(hue(Vec3(1, 0, 1)), 328, accuracy: 4)
    }

    func testBandWeightsArePartitionOfUnity() {
        for h in stride(from: 0.0, to: 360, by: 1.5) {
            let (a, b, t) = ResolvedLook.bandWeights(h)
            XCTAssertTrue((0..<8).contains(a) && (0..<8).contains(b))
            XCTAssertTrue(t >= 0 && t <= 1, "hue \(h) gave t=\(t)")
        }
        let g = ResolvedLook.bandWeights(HueBand.green.centerDegrees)
        XCTAssertEqual(g.0 == HueBand.green.rawValue ? 1 - g.2 : g.2, 1, accuracy: 1e-9)
    }

    // MARK: Tone curve

    func testToneCurvePinsMidGreyAndIsMonotonic() {
        for p in ProfileLibrary.all {
            let curve = ToneCurve(p.tone)
            XCTAssertEqual(curve(0.18), p.tone.midGrey, accuracy: 1e-9, p.id)
            var last = -1.0
            for i in 0...4000 {
                let x = pow(2, Double(i) / 4000 * 20 - 12) // -12...+8 stops
                let y = curve(x)
                XCTAssertGreaterThanOrEqual(y, last, "\(p.id) not monotonic at \(x)")
                XCTAssertLessThanOrEqual(y, p.tone.whiteLevel + 1e-9)
                last = y
            }
            XCTAssertEqual(curve(0), p.tone.blackLift, accuracy: 1e-9)
        }
    }

    func testToneCurveSlopeIsContinuousAtMidGrey() {
        let curve = ToneCurve(ToneParameters(contrast: 1.4, shoulder: 1.2, toe: 0.5))
        let h = 1e-5
        let below = (curve(0.18) - curve(0.18 - h)) / h, above = (curve(0.18 + h) - curve(0.18)) / h
        XCTAssertEqual(below, above, accuracy: 1e-2)
        // log-log slope at mid grey equals the contrast parameter
        XCTAssertEqual(above * 0.18 / curve(0.18), 1.4, accuracy: 2e-2)
    }

    func testHighlightsRollOffInsteadOfClipping() {
        let curve = ToneCurve(ProfileLibrary.defaultProfile.tone)
        let w1 = curve(1.0), w2 = curve(2.0), w4 = curve(4.0), w8 = curve(8.0)
        XCTAssertLessThan(w8, 1)
        XCTAssertGreaterThan(w2 - w1, w4 - w2)
        XCTAssertGreaterThan(w4 - w2, w8 - w4)
        XCTAssertGreaterThan(w1, 0.55, "diffuse white should still render bright")
    }

    func testToneCurveInverse() {
        let curve = ToneCurve(.neutral)
        for x in [0.01, 0.05, 0.18, 0.5, 1.0, 3.0] { XCTAssertEqual(curve.inverse(curve(x)), x, accuracy: x * 1e-4 + 1e-7) }
    }

    func testUserCurveIsMonotoneAndInterpolatesPoints() {
        let c = CurveEvaluator(CurvePoints([.init(0, 0), .init(0.25, 0.15), .init(0.6, 0.75), .init(1, 1)]))
        XCTAssertEqual(c(0.25), 0.15, accuracy: 1e-9); XCTAssertEqual(c(0.6), 0.75, accuracy: 1e-9)
        var last = -1.0
        for i in 0...1000 { let y = c(Double(i) / 1000); XCTAssertGreaterThanOrEqual(y, last - 1e-12); last = y }
        XCTAssertTrue(CurveEvaluator(.identity).isIdentity)
        XCTAssertEqual(CurvePoints([.init(.nan, 0), .init(0.5, 2)]).sanitized, .identity)
    }

    // MARK: Pipeline

    func testNeutralsStayNeutralThroughNeutralProfile() {
        let look = ResolvedLook(profile: .neutral, edits: .neutral)
        for stop in stride(from: -8.0, through: 6, by: 0.5) {
            let o = look.render(Vec3(0.18 * pow(2, stop)))
            XCTAssertEqual(o.x, o.y, accuracy: 2e-4, "stop \(stop)"); XCTAssertEqual(o.y, o.z, accuracy: 2e-4, "stop \(stop)")
        }
        XCTAssertEqual(look.render(Vec3(0.18)).y, 0.18, accuracy: 2e-3)
    }

    func testEveryProfileProducesFiniteInGamutOutput() {
        let p3 = RGBSpace.rec2020.matrix(to: .displayP3)
        var samples: [Vec3] = [Vec3(0), Vec3(0.18), Vec3(1), Vec3(30), Vec3(8, 0, 0), Vec3(0, 6, 0), Vec3(0, 0, 9), Vec3(0.0001, 0.3, 0.9)]
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<300 { samples.append(Vec3(Double.random(in: 0...4, using: &rng), Double.random(in: 0...4, using: &rng), Double.random(in: 0...4, using: &rng))) }
        for p in ProfileLibrary.all {
            let look = ResolvedLook(profile: p, edits: .neutral)
            for s in samples {
                let o = p3 * look.render(s)
                XCTAssertTrue(o.isFinite, "\(p.id) \(s)")
                XCTAssertGreaterThanOrEqual(o.minComponent, -1e-6, "\(p.id) \(s)"); XCTAssertLessThanOrEqual(o.maxComponent, 1 + 1e-6, "\(p.id) \(s)")
            }
        }
    }

    func testLuminanceIsMonotonicInExposureForEveryProfile() {
        let lw = RGBSpace.rec2020.luminanceWeights
        for p in ProfileLibrary.all {
            let look = ResolvedLook(profile: p, edits: .neutral)
            var last = -1.0
            for i in 0...160 {
                let y = lw.dot(look.render(Vec3(0.18 * pow(2, Double(i) / 10 - 9))))
                XCTAssertGreaterThanOrEqual(y, last - 1e-6, p.id); last = y
            }
        }
    }

    func testExposureSliderIsExactStops() {
        var e = EditParameters(); e.exposure = 1
        let a = ResolvedLook(profile: .neutral, edits: e).preMatrix * Vec3(0.1)
        XCTAssertEqual(a.y, 0.2, accuracy: 1e-9)
    }

    func testEditsMoveImageInExpectedDirection() {
        let lw = RGBSpace.rec2020.luminanceWeights
        let base = ResolvedLook(profile: .neutral, edits: .neutral)
        func lum(_ e: EditParameters, _ v: Double) -> Double { lw.dot(ResolvedLook(profile: .neutral, edits: e).render(Vec3(v))) }
        var e = EditParameters(); e.shadows = 0.8
        XCTAssertGreaterThan(lum(e, 0.02), lw.dot(base.render(Vec3(0.02))))
        XCTAssertEqual(lum(e, 0.18), lw.dot(base.render(Vec3(0.18))), accuracy: 1e-6, "shadows must not move mid grey")
        e = EditParameters(); e.highlights = -0.8
        XCTAssertLessThan(lum(e, 2.0), lw.dot(base.render(Vec3(2.0))))
        e = EditParameters(); e.contrast = 0.6
        XCTAssertLessThan(lum(e, 0.03), lw.dot(base.render(Vec3(0.03))))
        XCTAssertGreaterThan(lum(e, 0.8), lw.dot(base.render(Vec3(0.8))))
        e = EditParameters(); e.fade = 1
        XCTAssertGreaterThan(lum(e, 0), 0.05)
        e = EditParameters(); e.blackPoint = 1
        XCTAssertLessThan(lum(e, 0.03), lw.dot(base.render(Vec3(0.03))))
    }

    func testSaturationAndMonochrome() {
        let red = Vec3(0.5, 0.1, 0.08)
        func chroma(_ v: Vec3) -> Double { let l = OKLab.fromRec2020(v); return (l.y * l.y + l.z * l.z).squareRoot() }
        var e = EditParameters()
        let base = chroma(ResolvedLook(profile: .neutral, edits: e).render(red))
        e.saturation = 0.5
        XCTAssertGreaterThan(chroma(ResolvedLook(profile: .neutral, edits: e).render(red)), base)
        e.saturation = -1
        XCTAssertEqual(chroma(ResolvedLook(profile: .neutral, edits: e).render(red)), 0, accuracy: 2e-3)
        let bw = ResolvedLook(profile: ProfileLibrary.profile(id: "bw.press400")!, edits: .neutral).render(red)
        XCTAssertEqual(chroma(bw), 0, accuracy: 2e-3)
    }

    func testIntensityZeroEqualsNeutral() {
        var e = EditParameters(); e.intensity = 0
        let a = ResolvedLook(profile: ProfileLibrary.profile(id: "cine.night800t")!, edits: e)
        let n = ResolvedLook(profile: .neutral, edits: .neutral)
        for s in [Vec3(0.05, 0.1, 0.4), Vec3(0.18), Vec3(1.5, 0.7, 0.2)] {
            let x = a.render(s), y = n.render(s)
            XCTAssertEqual(x.x, y.x, accuracy: 1e-9); XCTAssertEqual(x.y, y.y, accuracy: 1e-9); XCTAssertEqual(x.z, y.z, accuracy: 1e-9)
        }
        XCTAssertEqual(a.effects.halation.intensity, 0); XCTAssertEqual(a.effects.grain.amplitude, 0)
    }

    func testHslBandOnlyAffectsItsHue() {
        var e = EditParameters(); e.hsl[HueBand.blue.rawValue].saturation = -1
        let look = ResolvedLook(profile: .neutral, edits: e), base = ResolvedLook(profile: .neutral, edits: .neutral)
        func chroma(_ v: Vec3) -> Double { let l = OKLab.fromRec2020(v); return (l.y * l.y + l.z * l.z).squareRoot() }
        let blue = RGBSpace.sRGB.matrix(to: .rec2020) * Vec3(0.05, 0.08, 0.5), red = RGBSpace.sRGB.matrix(to: .rec2020) * Vec3(0.5, 0.06, 0.05)
        XCTAssertLessThan(chroma(look.render(blue)), chroma(base.render(blue)) * 0.2)
        XCTAssertEqual(chroma(look.render(red)), chroma(base.render(red)), accuracy: 1e-6)
    }

    func testSkinProtectionReducesProfileShiftOnSkin() {
        var p = FilmProfile.neutral
        p.bands = HueBand.allCases.map { _ in BandAdjustment(hue: 20, saturation: 0.3, luminance: 0) }
        let skin = RGBSpace.sRGB.matrix(to: .rec2020) * Vec3(0.55, 0.33, 0.24)
        var e = EditParameters()
        let unprotected = ResolvedLook(profile: p, edits: e).render(skin)
        e.skinProtection = 1
        let protected = ResolvedLook(profile: p, edits: e).render(skin)
        let reference = ResolvedLook(profile: .neutral, edits: .neutral).render(skin)
        func dist(_ a: Vec3, _ b: Vec3) -> Double { let d = OKLab.fromRec2020(a) - OKLab.fromRec2020(b); return d.dot(d).squareRoot() }
        XCTAssertLessThan(dist(protected, reference), dist(unprotected, reference) * 0.5)
    }

    // MARK: LUT

    func testLUTMatchesReferencePipeline() {
        var rng = SystemRandomNumberGenerator()
        var worst = 0.0, sum = 0.0, n = 0.0
        for id in ["cature.original", "neg.portrait400", "cine.night800t", "bw.press400", "cine.threestrip"] {
            let look = ResolvedLook(profile: ProfileLibrary.profile(id: id)!, edits: .neutral)
            let lut = LookLUT.bake(look, size: 64)
            XCTAssertEqual(lut.data.count, 64 * 64 * 64 * 4)
            for _ in 0..<1500 {
                let stop = Double.random(in: -6...4, using: &rng)
                let base = 0.18 * pow(2, stop)
                let s = Vec3(base * Double.random(in: 0.3...1.7, using: &rng), base * Double.random(in: 0.3...1.7, using: &rng), base * Double.random(in: 0.3...1.7, using: &rng))
                let pre = look.preMatrix * s
                let a = lut.sample(pre), b = look.applyLook(pre)
                let err = max(abs(TransferFunction.sRGBEncode(a.x) - TransferFunction.sRGBEncode(b.x)),
                              abs(TransferFunction.sRGBEncode(a.y) - TransferFunction.sRGBEncode(b.y)),
                              abs(TransferFunction.sRGBEncode(a.z) - TransferFunction.sRGBEncode(b.z)))
                worst = max(worst, err); sum += err; n += 1
            }
        }
        print("LUT error: mean \(sum / n) worst \(worst) (display-encoded units)")
        XCTAssertLessThan(sum / n, 0.004, "mean LUT error should be below one 8-bit code value")
        XCTAssertLessThan(worst, 0.04)
    }

    func testDisplayReferredLUTIsNearIdentityForNeutralGreys() {
        let lut = LookLUT.bake(ResolvedLook(profile: .neutral, edits: .neutral), source: .displayReferred, size: 33)
        for v in [0.05, 0.18, 0.4, 0.7] {
            let o = lut.sample(Vec3(v))
            XCTAssertEqual(o.x, o.y, accuracy: 2e-3); XCTAssertEqual(o.y, o.z, accuracy: 2e-3)
            XCTAssertEqual(o.y, v, accuracy: 0.12, "processed sources should come back near where they started")
        }
    }

    func testLUTBakePerformance() {
        let look = ResolvedLook(profile: ProfileLibrary.defaultProfile, edits: .neutral)
        measure { _ = LookLUT.bake(look, size: 32) }
    }

    func testShaperRoundTrip() {
        for v in [0.0, 0.001, 0.18, 1, 12, 32] { XCTAssertEqual(LUTShaper.scene.decode(LUTShaper.scene.encode(v)), v, accuracy: 1e-9) }
        XCTAssertEqual(LUTShaper.scene.encode(100), 1)
    }
}
