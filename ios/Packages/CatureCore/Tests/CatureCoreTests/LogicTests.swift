import XCTest
@testable import CatureCore

final class ProfileLibraryTests: XCTestCase {
    func testLibraryIsCompleteAndUnique() {
        let all = ProfileLibrary.all
        XCTAssertGreaterThanOrEqual(all.count, 50)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "profile ids must be unique")
        XCTAssertEqual(Set(all.map(\.name)).count, all.count, "profile names must be unique")
        XCTAssertNotNil(ProfileLibrary.profile(id: ProfileLibrary.defaultProfileID))
        for f in [ProfileFamily.cature, .colorNegative, .cinema, .monochrome] { XCTAssertFalse(ProfileLibrary.profiles(in: f).isEmpty) }
        for p in all {
            XCTAssertEqual(p, p.sanitized, "\(p.id) must already be within valid ranges")
            XCTAssertFalse(p.summary.isEmpty)
            XCTAssertEqual(p.bands.count, 8)
            if p.family == .monochrome { XCTAssertNotNil(p.monochrome) }
        }
    }

    func testCrosstalkPreservesNeutrals() {
        for p in ProfileLibrary.all {
            let o = p.crosstalkMatrix * Vec3(0.4)
            XCTAssertEqual(o.x, 0.4, accuracy: 1e-12); XCTAssertEqual(o.y, 0.4, accuracy: 1e-12); XCTAssertEqual(o.z, 0.4, accuracy: 1e-12)
        }
    }

    func testProfilesAreDistinctLooks() {
        // Every profile must render a test colour differently from every other one.
        let probe = [Vec3(0.3, 0.18, 0.1), Vec3(0.05, 0.12, 0.3), Vec3(0.9, 0.9, 0.85), Vec3(0.02, 0.03, 0.02)]
        var seen: [String: String] = [:]
        for p in ProfileLibrary.all {
            let look = ResolvedLook(profile: p, edits: .neutral)
            let key = probe.map { let o = look.render($0); return String(format: "%.4f,%.4f,%.4f", o.x, o.y, o.z) }.joined(separator: "|")
                + String(format: "|%.3f|%.3f", look.effects.grain.amplitude, look.effects.halation.intensity)
            XCTAssertNil(seen[key], "\(p.id) renders identically to \(seen[key] ?? "")")
            seen[key] = p.id
        }
    }

    func testSanitizeClampsHostileProfile() {
        var p = FilmProfile.neutral
        p.tone.contrast = 900; p.saturation = -4; p.crosstalk = [9, 9]; p.bands = []; p.grain.amplitude = 50; p.shadowTint = [.nan, 3]
        let s = p.sanitized
        XCTAssertEqual(s.tone.contrast, 3); XCTAssertEqual(s.saturation, 0); XCTAssertEqual(s.crosstalk, [0, 0, 0, 0, 0, 0])
        XCTAssertEqual(s.bands.count, 8); XCTAssertEqual(s.grain.amplitude, 0.25); XCTAssertEqual(s.shadowTint, [0, 0.1])
        XCTAssertTrue(ResolvedLook(profile: p, edits: .neutral).render(Vec3(0.18)).isFinite)
    }
}

final class RecipeTests: XCTestCase {
    func testRoundTrip() throws {
        var e = EditParameters(); e.exposure = 0.5; e.grainAmount = 1.2; e.hsl[3].hue = 0.4; e.curveLuma = CurvePoints([.init(0, 0.05), .init(1, 0.95)])
        e.crop.width = 0.5
        let r = Recipe(name: "Test", baseProfileID: "neg.portrait400", edits: e)
        XCTAssertEqual(r.edits.crop, .identity, "recipes never carry a crop")
        let back = try RecipeCodec.decode(try RecipeCodec.encode(r))
        XCTAssertEqual(back.name, "Test"); XCTAssertEqual(back.edits, r.edits); XCTAssertEqual(back.schemaVersion, 1); XCTAssertEqual(back.engineVersion, RenderEngine.version)
    }

    func testShareLinkRoundTripGetsNewIdentity() throws {
        let r = RecipeLibrary.bundled[0]
        let url = try RecipeCodec.shareURL(for: r)
        XCTAssertEqual(url.scheme, "cature"); XCTAssertLessThan(url.absoluteString.count, 2900, "must fit in a QR code")
        let back = try RecipeCodec.recipe(from: url)
        XCTAssertEqual(back.edits, r.edits); XCTAssertNotEqual(back.id, r.id)
    }

    func testRejectsUnsupportedAndMalformed() {
        func json(_ s: String) -> Data { Data(s.utf8) }
        XCTAssertThrowsError(try RecipeCodec.decode(json("{\"schemaVersion\":99}"))) { XCTAssertEqual($0 as? RecipeError, .unsupportedSchema(99)) }
        XCTAssertThrowsError(try RecipeCodec.decode(json("{\"schemaVersion\":1,\"engineVersion\":42}"))) { XCTAssertEqual($0 as? RecipeError, .unsupportedEngine(42)) }
        XCTAssertThrowsError(try RecipeCodec.decode(json("not json"))) { XCTAssertEqual($0 as? RecipeError, .malformed) }
        XCTAssertThrowsError(try RecipeCodec.decode(Data(count: Recipe.maxEncodedBytes + 1))) { XCTAssertEqual($0 as? RecipeError, .tooLarge) }
        XCTAssertThrowsError(try RecipeCodec.recipe(from: URL(string: "cature://recipe?d=%%%")!))
        XCTAssertThrowsError(try RecipeCodec.recipe(from: URL(string: "https://example.com/x")!)) { XCTAssertEqual($0 as? RecipeError, .invalidLink) }
    }

    func testImportedValuesAreClampedAndUnknownKeysIgnored() throws {
        let raw = """
        {"schemaVersion":1,"engineVersion":1,"id":"0C0A7E01-0000-4000-8000-0000000000AA","name":"   ","notes":"","baseProfileID":"cature.original",
         "profileVersion":1,"createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z",
         "edits":{"exposure":99,"saturation":-7,"futureField":123,"grainAmount":1e9,"hsl":[{"hue":5,"saturation":5,"luminance":5}],"crop":{"x":0.5,"y":0,"width":0.2,"height":1,"straighten":0,"quarterTurns":0,"flipHorizontal":false,"flipVertical":false,"perspectiveH":0,"perspectiveV":0}}}
        """
        let r = try RecipeCodec.decode(Data(raw.utf8))
        XCTAssertEqual(r.name, "Untitled Recipe"); XCTAssertEqual(r.edits.exposure, 4); XCTAssertEqual(r.edits.saturation, -1)
        XCTAssertEqual(r.edits.grainAmount, 2); XCTAssertEqual(r.edits.hsl.count, 8); XCTAssertEqual(r.edits.hsl[0].saturation, 1); XCTAssertEqual(r.edits.crop, .identity)
    }

    func testUnknownProfileNeedsEmbeddedProfile() throws {
        var custom = FilmProfile.neutral; custom.id = "custom.abc"; custom.family = .custom
        var r = Recipe(name: "Mine", baseProfileID: "custom.abc")
        XCTAssertThrowsError(try RecipeCodec.decode(try RecipeCodec.encode(r))) { XCTAssertEqual($0 as? RecipeError, .unknownProfile("custom.abc")) }
        r.embeddedProfile = custom
        XCTAssertEqual(try RecipeCodec.decode(try RecipeCodec.encode(r)).embeddedProfile?.id, "custom.abc")
    }

    func testBundledRecipesAreValid() throws {
        XCTAssertEqual(Set(RecipeLibrary.bundled.map(\.id)).count, RecipeLibrary.bundled.count)
        for r in RecipeLibrary.bundled {
            XCTAssertNotNil(ProfileLibrary.profile(id: r.baseProfileID), r.name)
            XCTAssertEqual(try RecipeCodec.decode(try RecipeCodec.encode(r)).edits, r.edits.sanitized)
        }
    }

    func testEffectOverridesInheritFromProfile() {
        let p = ProfileLibrary.profile(id: "cine.night800t")!
        var e = EditParameters()
        XCTAssertEqual(ResolvedLook(profile: p, edits: e).effects.halation.intensity, p.halation.intensity, accuracy: 1e-9)
        e.halationIntensity = 0
        XCTAssertEqual(ResolvedLook(profile: p, edits: e).effects.halation.intensity, 0)
        e.grainStyle = .coarse; e.grainAmount = 0.5
        XCTAssertEqual(ResolvedLook(profile: p, edits: e).effects.grain.amplitude, GrainStyle.coarse.preset!.amplitude * 0.5, accuracy: 1e-9)
        XCTAssertEqual(ResolvedLook(profile: ProfileLibrary.profile(id: "bw.press400")!, edits: .neutral).effects.grain.chroma, 0)
    }
}

final class GrainTests: XCTestCase {
    let p = GrainParameters(amplitude: 0.05, size: 1.6, roughness: 0.5, chroma: 0.6, shadowBias: 0.5)

    func testDeterministicPerPhoto() {
        let s = GrainModel.seeds(for: "photo-A")
        XCTAssertEqual(s.0, GrainModel.seeds(for: "photo-A").0)
        let a = GrainModel.grain(xPixel: 120, yPixel: 77, luma: 0.4, parameters: p, renderScale: 1, seeds: s)
        XCTAssertEqual(a, GrainModel.grain(xPixel: 120, yPixel: 77, luma: 0.4, parameters: p, renderScale: 1, seeds: s))
        let b = GrainModel.grain(xPixel: 120, yPixel: 77, luma: 0.4, parameters: p, renderScale: 1, seeds: GrainModel.seeds(for: "photo-B"))
        XCTAssertNotEqual(a, b, "different photos must get different grain")
    }

    func testResolutionIndependence() {
        // The same scene point rendered at half size must sample the same grain.
        let s = GrainModel.seeds(for: "x")
        let full = GrainModel.grain(xPixel: 400, yPixel: 300, luma: 0.5, parameters: p, renderScale: 1, seeds: s)
        let half = GrainModel.grain(xPixel: 200, yPixel: 150, luma: 0.5, parameters: p, renderScale: 0.5, seeds: s)
        XCTAssertEqual(full, half)
        XCTAssertEqual(GrainModel.renderScale(longEdge: 4032), 1); XCTAssertEqual(GrainModel.renderScale(longEdge: 2016), 0.5)
    }

    func testStatistics() {
        let s = GrainModel.seeds(for: "stats")
        var sum = Vec3.zero, sq = 0.0, n = 0.0, corr = 0.0
        for y in 0..<160 { for x in 0..<160 {
            let g = GrainModel.grain(xPixel: Double(x) * 3.1, yPixel: Double(y) * 3.1, luma: 0.4, parameters: p, renderScale: 1, seeds: s)
            sum = sum + g; sq += g.y * g.y; corr += g.x * g.y; n += 1
        } }
        XCTAssertEqual(sum.y / n, 0, accuracy: 0.003, "grain must be zero-mean (no brightness shift)")
        let sd = (sq / n).squareRoot()
        XCTAssertGreaterThan(sd, 0.008); XCTAssertLessThan(sd, 0.05)
        XCTAssertGreaterThan(corr / n, 0, "colour grain keeps a shared luminance component")
        let mono = GrainModel.grain(xPixel: 5, yPixel: 9, luma: 0.4, parameters: GrainParameters(amplitude: 0.05, chroma: 0), renderScale: 1, seeds: s)
        XCTAssertEqual(mono.x, mono.y); XCTAssertEqual(mono.y, mono.z)
        XCTAssertEqual(GrainModel.grain(xPixel: 5, yPixel: 9, luma: 0.4, parameters: .none, renderScale: 1, seeds: s), .zero)
    }

    func testLuminanceResponse() {
        let mid = GrainModel.amplitudeWeight(luma: 0.4, shadowBias: 0.5)
        XCTAssertGreaterThan(mid, GrainModel.amplitudeWeight(luma: 0.98, shadowBias: 0.5))
        XCTAssertGreaterThan(mid, GrainModel.amplitudeWeight(luma: 0.0, shadowBias: 0.5))
        XCTAssertGreaterThan(GrainModel.amplitudeWeight(luma: 0.15, shadowBias: 1), GrainModel.amplitudeWeight(luma: 0.15, shadowBias: 0))
    }
}

final class FusionTests: XCTestCase {
    let frames = [FusionMath.Frame(bias: 0), FusionMath.Frame(bias: -2), FusionMath.Frame(bias: 1.5)]

    func testStaticSceneIsUnchanged() {
        let v = Vec3(0.2, 0.15, 0.1)
        let o = FusionMath.merge(samples: [v, v, v], frames: frames, referenceIndex: 0)
        XCTAssertEqual(o.x, v.x, accuracy: 1e-12); XCTAssertEqual(o.z, v.z, accuracy: 1e-12)
    }

    func testHighlightsComeFromUnderexposedFrame() {
        // True radiance 3.0: reference and over frames clip at 1.0 (and at 1/2^1.5 after normalisation), the -2 EV frame holds it.
        let truth = Vec3(3.0)
        let samples = [Vec3(1.0), truth, Vec3(pow(2, -1.5))]
        let o = FusionMath.merge(samples: samples, frames: frames, referenceIndex: 0)
        XCTAssertEqual(o.y, 3.0, accuracy: 0.05)
    }

    func testShadowsFavourLongExposure() {
        let noisyRef = Vec3(0.012), clean = Vec3(0.010), under = Vec3(0.02)
        let o = FusionMath.merge(samples: [noisyRef, under, clean], frames: frames, referenceIndex: 0)
        XCTAssertLessThan(abs(o.y - 0.010), abs(o.y - 0.02))
        XCTAssertGreaterThan(FusionMath.noiseWeight(bias: 1.5), FusionMath.noiseWeight(bias: 0))
    }

    func testMovingSubjectIsRejected() {
        let ref = Vec3(0.2)
        let o = FusionMath.merge(samples: [ref, Vec3(0.9), Vec3(0.01)], frames: frames, referenceIndex: 0)
        XCTAssertEqual(o.y, 0.2, accuracy: 0.01, "ghosted samples must not bleed into the reference")
        XCTAssertEqual(FusionMath.ghostWeight(reference: 0.2, candidate: 0.2, bias: 0), 1)
        XCTAssertEqual(FusionMath.ghostWeight(reference: 0.2, candidate: 1.5, bias: 0), 0)
    }

    func testAllClippedFallsBackToDarkestFrame() {
        let o = FusionMath.merge(samples: [Vec3(1), Vec3(4), Vec3(0.35)], frames: frames, referenceIndex: 0)
        XCTAssertEqual(o.y, 4)
    }

    func testDecision() {
        XCTAssertEqual(FusionMath.decide(frameCount: 3, maxAlignmentShift: 5, longEdge: 4000, ghostFraction: 0.02).outcome, .fuse)
        XCTAssertEqual(FusionMath.decide(frameCount: 3, maxAlignmentShift: 400, longEdge: 4000, ghostFraction: 0.02).outcome, .fallbackSingleFrame)
        XCTAssertEqual(FusionMath.decide(frameCount: 3, maxAlignmentShift: 5, longEdge: 4000, ghostFraction: 0.6).outcome, .fallbackSingleFrame)
        XCTAssertEqual(FusionMath.decide(frameCount: 1, maxAlignmentShift: 0, longEdge: 4000, ghostFraction: 0).outcome, .fallbackSingleFrame)
        XCTAssertEqual(FusionMath.bracketBiases(count: 3, lowLight: false).first, 0)
        XCTAssertEqual(FusionMath.bracketBiases(count: 1, lowLight: false), [0])
    }
}

final class CapturePlannerTests: XCTestCase {
    let pro = CameraCapabilities(supportsBayerRAW: true, supportsProRAW: true, maxBracketedFrames: 4, hasFlash: true)
    let noRaw = CameraCapabilities()
    let proOnly = CameraCapabilities(supportsBayerRAW: false, supportsProRAW: true, maxBracketedFrames: 0)

    func testOnlyModesTheCameraCanShootAreOffered() {
        XCTAssertEqual(CapturePlanner.availableModes(capabilities: pro), CaptureMode.allCases)
        XCTAssertEqual(CapturePlanner.availableModes(capabilities: noRaw), [.standard])
        XCTAssertEqual(Set(CapturePlanner.availableModes(capabilities: proOnly)), [.naturalRAW, .proRAW, .standard])
        let bayerOnly = CameraCapabilities(supportsBayerRAW: true, supportsProRAW: false, maxBracketedFrames: 3)
        XCTAssertFalse(CapturePlanner.availableModes(capabilities: bayerOnly).contains(.proRAW))
        // A saved choice the camera can't honour quietly becomes one that works, with nothing to explain.
        XCTAssertEqual(CapturePlanner.usableMode(.proRAW, capabilities: bayerOnly), .naturalRAW)
        XCTAssertNil(CapturePlanner.plan(mode: CapturePlanner.usableMode(.proRAW, capabilities: bayerOnly), capabilities: bayerOnly).fallbackReason)
        XCTAssertEqual(CapturePlanner.usableMode(.cinematicFusion, capabilities: noRaw), .standard)
        XCTAssertNil(CapturePlanner.plan(mode: CapturePlanner.usableMode(.naturalRAW, capabilities: noRaw), capabilities: noRaw).fallbackReason)
        XCTAssertEqual(CapturePlanner.usableMode(.cinematicFusion, capabilities: pro), .cinematicFusion)
    }

    func testModesMapToFormats() {
        XCTAssertEqual(CapturePlanner.plan(mode: .naturalRAW, capabilities: pro).format, .bayerRAW)
        XCTAssertEqual(CapturePlanner.plan(mode: .proRAW, capabilities: pro).format, .proRAW)
        XCTAssertEqual(CapturePlanner.plan(mode: .standard, capabilities: pro).format, .processedHEIC)
        let f = CapturePlanner.plan(mode: .cinematicFusion, capabilities: pro)
        XCTAssertEqual(f.format, .bracketedRAW); XCTAssertEqual(f.bracketBiases.count, 3); XCTAssertNil(f.fallbackReason)
    }

    func testUnsupportedHardwareFallsBackHonestly() {
        let a = CapturePlanner.plan(mode: .naturalRAW, capabilities: noRaw)
        XCTAssertEqual(a.format, .processedHEIC); XCTAssertNotNil(a.fallbackReason)
        let b = CapturePlanner.plan(mode: .naturalRAW, capabilities: proOnly)
        XCTAssertEqual(b.format, .proRAW); XCTAssertNotNil(b.fallbackReason)
        let c = CapturePlanner.plan(mode: .proRAW, capabilities: CameraCapabilities(supportsBayerRAW: true))
        XCTAssertEqual(c.format, .bayerRAW); XCTAssertNotNil(c.fallbackReason)
        XCTAssertEqual(CapturePlanner.plan(mode: .cinematicFusion, capabilities: proOnly).format, .proRAW)
    }

    func testFusionFallsBackToSingleFrame() {
        for plan in [CapturePlanner.plan(mode: .cinematicFusion, capabilities: pro, flashOn: true),
                     CapturePlanner.plan(mode: .cinematicFusion, capabilities: pro, subjectMoving: true),
                     CapturePlanner.plan(mode: .cinematicFusion, capabilities: pro, thermalConstrained: true),
                     CapturePlanner.plan(mode: .cinematicFusion, capabilities: CameraCapabilities(supportsBayerRAW: true, maxBracketedFrames: 1))] {
            XCTAssertEqual(plan.format, .bayerRAW); XCTAssertNotNil(plan.fallbackReason); XCTAssertEqual(plan.bracketBiases, [0])
        }
    }

    func testFormatHonesty() {
        XCTAssertTrue(CaptureFormat.proRAW.provenance.contains("Apple"))
        XCTAssertFalse(CaptureFormat.processedHEIC.isRAW); XCTAssertTrue(CaptureFormat.bracketedRAW.isRAW)
    }

    func testExposureMath() {
        XCTAssertEqual(ExposureMath.shutterLabel(1.0 / 60), "1/60"); XCTAssertEqual(ExposureMath.shutterLabel(2), "2.0\"")
        XCTAssertEqual(ExposureMath.ev100(aperture: 1, shutter: 1, iso: 100), 0, accuracy: 1e-9)
        let v = ExposureMath.logValue(0.5, min: 50, max: 3200)
        XCTAssertEqual(ExposureMath.logPosition(v, min: 50, max: 3200), 0.5, accuracy: 1e-9)
        XCTAssertEqual(ExposureMath.kelvinLabel(5512), "5500K")
    }
}

final class RulesTests: XCTestCase {
    func testRollLimits() {
        var r = RollState(length: .thirtySix, exposuresTaken: 35, isFinished: false, policy: .whenRollCompletes)
        XCTAssertTrue(r.canExpose); XCTAssertEqual(r.remaining, 1); XCTAssertEqual(r.counter, "35/36")
        XCTAssertFalse(r.isDeveloped(capturedAt: Date()))
        r.exposuresTaken = 36
        XCTAssertFalse(r.canExpose); XCTAssertTrue(r.isDeveloped(capturedAt: Date()))
        let u = RollState(length: .unlimited, exposuresTaken: 500, isFinished: false, policy: .immediate)
        XCTAssertTrue(u.canExpose); XCTAssertNil(u.remaining); XCTAssertTrue(u.isDeveloped(capturedAt: Date()))
        XCTAssertFalse(RollState(length: .twelve, exposuresTaken: 2, isFinished: true, policy: .immediate).canExpose)
        XCTAssertEqual(RollLength.allCases.compactMap(\.limit), [12, 24, 27, 36])
    }

    func testDelayedDevelopment() {
        let shot = Date(timeIntervalSince1970: 1_000_000)
        let r = RollState(length: .unlimited, exposuresTaken: 1, isFinished: false, policy: .afterDelay(seconds: 3600))
        XCTAssertFalse(r.isDeveloped(capturedAt: shot, now: shot.addingTimeInterval(3599)))
        XCTAssertTrue(r.isDeveloped(capturedAt: shot, now: shot.addingTimeInterval(3600)))
        XCTAssertEqual(r.developsAt(capturedAt: shot), shot.addingTimeInterval(3600))
    }

    func testSessionDurations() {
        let t = Date(timeIntervalSince1970: 2_000_000), sun = t.addingTimeInterval(5 * 3600)
        XCTAssertEqual(SessionDuration.oneHour.endDate(from: t, sunrise: nil), t.addingTimeInterval(3600))
        XCTAssertEqual(SessionDuration.untilSunrise.endDate(from: t, sunrise: sun), sun)
        XCTAssertNotNil(SessionDuration.untilSunrise.endDate(from: t, sunrise: nil))
        XCTAssertNil(SessionDuration.manual.endDate(from: t, sunrise: sun))
        XCTAssertEqual(SessionDuration.until(t.addingTimeInterval(-50)).endDate(from: t, sunrise: nil), t.addingTimeInterval(60))
        XCTAssertTrue(SessionRules.isActive(startedAt: t, endsAt: sun, endedAt: nil, now: t.addingTimeInterval(60)))
        XCTAssertFalse(SessionRules.isActive(startedAt: t, endsAt: sun, endedAt: nil, now: sun))
        XCTAssertFalse(SessionRules.isActive(startedAt: t, endsAt: nil, endedAt: t.addingTimeInterval(10), now: t.addingTimeInterval(11)))
        XCTAssertEqual(SessionRules.statusLabel(duration: .untilSunrise, endsAt: sun, active: true, now: t), "SHARING UNTIL SUNRISE")
        XCTAssertEqual(SessionRules.statusLabel(duration: .oneHour, endsAt: t.addingTimeInterval(1800), active: true, now: t), "SHARING · 30 MIN LEFT")
        XCTAssertEqual(SessionRules.statusLabel(duration: nil, endsAt: nil, active: false), "SHARING ENDED")
        XCTAssertFalse(SessionRules.isRevealed(revealAt: sun, now: t)); XCTAssertTrue(SessionRules.isRevealed(revealAt: nil, now: t))
    }

    func testInviteLinks() {
        let token = String(repeating: "aB3-_", count: 9).prefix(43).description
        XCTAssertTrue(InviteLink.isValid(token: token))
        let url = InviteLink.url(token: token)!
        XCTAssertEqual(InviteLink.token(from: url), token)
        XCTAssertEqual(InviteLink.token(fromUserInput: "  \(url.absoluteString)\n"), token)
        XCTAssertEqual(InviteLink.token(fromUserInput: token), token)
        XCTAssertNil(InviteLink.url(token: "short")); XCTAssertNil(InviteLink.token(fromUserInput: token + "!"))
        XCTAssertNil(InviteLink.token(from: URL(string: "cature://recipe?t=\(token)")!))
        XCTAssertNil(InviteLink.token(from: URL(string: "cature://join?t=../../etc/passwd")!))
    }

    func testSunriseAgainstKnownValues() {
        // 21 June 2026, London (51.5074 N, 0.1278 W): sunrise 03:43 UTC.
        var c = DateComponents(); c.year = 2026; c.month = 6; c.day = 21; c.hour = 12; c.timeZone = TimeZone(identifier: "UTC")
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let noon = cal.date(from: c)!
        let s = SunCalculator.sunrise(onUTCDayOf: noon, latitude: 51.5074, longitude: -0.1278)!
        let comps = cal.dateComponents([.hour, .minute], from: s)
        XCTAssertEqual(Double(comps.hour! * 60 + comps.minute!), 3 * 60 + 43, accuracy: 4)
        // Equator at equinox: about 06:00 local solar time.
        c.month = 3; c.day = 20
        let eq = SunCalculator.sunrise(onUTCDayOf: cal.date(from: c)!, latitude: 0, longitude: 0)!
        let ec = cal.dateComponents([.hour, .minute], from: eq)
        XCTAssertEqual(Double(ec.hour! * 60 + ec.minute!), 6 * 60 + 4, accuracy: 6)
        // Next sunrise is always in the future and within ~a day at mid latitudes.
        let next = SunCalculator.nextSunrise(after: noon, latitude: 40.7, longitude: -74)!
        XCTAssertGreaterThan(next, noon); XCTAssertLessThan(next.timeIntervalSince(noon), 26 * 3600)
        // Polar night has no sunrise.
        c.month = 12; c.day = 21
        XCTAssertNil(SunCalculator.sunrise(onUTCDayOf: cal.date(from: c)!, latitude: 78, longitude: 15))
    }

    func testExportNamingAndSizing() {
        var s = ExportSettings(); s.namePattern = "{profile}/{date}:{seq}"
        let name = s.fileName(sequence: 7, date: Date(timeIntervalSince1970: 0), profileName: "Portrait 400", timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(name, "portrait-400_19700101_0007")
        XCTAssertEqual(ExportSize.longEdge(2048).scale(forLongEdge: 4096), 0.5); XCTAssertEqual(ExportSize.longEdge(8000).scale(forLongEdge: 4096), 1)
        XCTAssertEqual(ExportSize.full.scale(forLongEdge: 4096), 1)
        XCTAssertTrue(ExportFormat.rawPlusRendered.includesOriginal && ExportFormat.rawPlusRendered.includesRendered)
        XCTAssertFalse(ExportFormat.originalRAW.includesRendered)
        XCTAssertEqual(ByteFormat.string(1_500_000), "1.5 MB"); XCTAssertEqual(ByteFormat.string(12), "12 B")
    }

    func testEditHistory() {
        var h = EditHistory(initial: 0, limit: 4)
        XCTAssertFalse(h.canUndo)
        h.push(1); h.push(1); h.push(2)
        XCTAssertEqual(h.states, [0, 1, 2])
        XCTAssertEqual(h.undo(), 1); XCTAssertTrue(h.canRedo)
        h.push(5)
        XCTAssertEqual(h.states, [0, 1, 5]); XCTAssertFalse(h.canRedo)
        XCTAssertEqual(h.undo(), 1); XCTAssertEqual(h.redo(), 5); XCTAssertEqual(h.redo(), 5)
        h.push(6); h.push(7)
        XCTAssertEqual(h.states.count, 4); XCTAssertEqual(h.current, 7)
        XCTAssertEqual(h.undo(), 6); XCTAssertEqual(h.undo(), 5); XCTAssertEqual(h.undo(), 1); XCTAssertEqual(h.undo(), 1)
    }

    func testCropSanitize() {
        let c = CropParameters(x: 0.9, y: -1, width: 0.5, height: 3, straighten: 80, quarterTurns: -1, aspect: -2).sanitized
        XCTAssertEqual(c.x, 0.5); XCTAssertEqual(c.y, 0); XCTAssertEqual(c.height, 1); XCTAssertEqual(c.straighten, 45); XCTAssertEqual(c.quarterTurns, 3); XCTAssertNil(c.aspect)
    }
}

final class AnalysisTests: XCTestCase {
    func testAutoLookAcceptsTheFirstSceneAtOnce() {
        var selector = AutoLookSelector()
        XCTAssertEqual(selector.update(.portrait), .portrait)
        XCTAssertNil(selector.update(.portrait))
    }

    func testAutoLookNeedsARepeatedReadingBeforeSwitching() {
        var selector = AutoLookSelector(confirmations: 2)
        _ = selector.update(.portrait)
        XCTAssertNil(selector.update(.night), "One stray reading must not change the film")
        XCTAssertNil(selector.update(.portrait))
        XCTAssertNil(selector.update(.night))
        XCTAssertEqual(selector.update(.night), .night)
        XCTAssertEqual(selector.stable, .night)
    }

    func testAutoLookAlwaysHasAProfileForEveryScene() {
        for scene in SceneKind.allCases {
            let picks = SceneIntelligence.recommendedProfiles(for: scene)
            XCTAssertFalse(picks.isEmpty)
            XCTAssertNotNil(ProfileLibrary.profile(id: picks[0]), "\(scene) recommends a film that does not exist")
        }
    }

    func histogram(_ value: UInt8, clippedFraction: Double = 0, darkFraction: Double = 0) -> Histogram {
        let w = 100, h = 100
        var bytes = [UInt8](repeating: value, count: w * h * 4)
        let clip = Int(Double(w * h) * clippedFraction), dark = Int(Double(w * h) * darkFraction)
        for i in 0..<clip { for c in 0..<3 { bytes[i * 4 + c] = 255 } }
        for i in clip..<(clip + dark) { for c in 0..<3 { bytes[i * 4 + c] = 4 } }
        return bytes.withUnsafeBufferPointer { Histogram(bytes: $0, width: w, height: h, bytesPerRow: w * 4) }
    }

    func testHistogram() {
        let h = histogram(128, clippedFraction: 0.1)
        XCTAssertEqual(h.sampleCount, 10_000); XCTAssertEqual(h.highlightClipping, 0.1, accuracy: 1e-9)
        XCTAssertEqual(h.luma.reduce(0, +), 10_000); XCTAssertEqual(h.percentile(0.5), 0.5, accuracy: 0.02)
        XCTAssertEqual(Histogram().meanLuma, 0)
    }

    func testExposureAdvice() {
        XCTAssertEqual(SceneIntelligence.exposureAdvice(histogram: histogram(128, clippedFraction: 0.2), iso: 100, shutterSeconds: 0.01).biasDelta, -1)
        XCTAssertEqual(SceneIntelligence.exposureAdvice(histogram: histogram(20), iso: 100, shutterSeconds: 0.01).biasDelta, 0.5)
        let ok = SceneIntelligence.exposureAdvice(histogram: histogram(120), iso: 100, shutterSeconds: 0.01)
        XCTAssertEqual(ok.biasDelta, 0); XCTAssertNil(ok.message)
        XCTAssertTrue(SceneIntelligence.exposureAdvice(histogram: histogram(120, clippedFraction: 0.03, darkFraction: 0.4), iso: 100, shutterSeconds: 0.01).suggestFusion)
        XCTAssertTrue(SceneIntelligence.exposureAdvice(histogram: histogram(120), iso: 1600, shutterSeconds: 0.1).suggestFusion)
    }

    func testSceneClassificationAndRecommendations() {
        let h = histogram(120)
        XCTAssertEqual(SceneIntelligence.classify(labels: [:], faceCount: 1, histogram: h, colorTemperature: nil, hourOfDay: nil), .portrait)
        XCTAssertEqual(SceneIntelligence.classify(labels: ["food": 0.9], faceCount: 0, histogram: h, colorTemperature: nil, hourOfDay: nil), .food)
        XCTAssertEqual(SceneIntelligence.classify(labels: [:], faceCount: 0, histogram: histogram(10), colorTemperature: nil, hourOfDay: 23), .night)
        XCTAssertEqual(SceneIntelligence.classify(labels: ["mountain": 0.8], faceCount: 0, histogram: h, colorTemperature: 5600, hourOfDay: 12), .landscape)
        XCTAssertEqual(SceneIntelligence.classify(labels: [:], faceCount: 0, histogram: h, colorTemperature: nil, hourOfDay: nil), .general)
        for scene in SceneKind.allCases {
            let recs = SceneIntelligence.recommendedProfiles(for: scene)
            XCTAssertFalse(recs.isEmpty)
            for id in recs { XCTAssertNotNil(ProfileLibrary.profile(id: id), "\(scene) recommends unknown profile \(id)") }
        }
        XCTAssertEqual(SceneIntelligence.recommendedProfiles(for: .night, favorites: ["cine.500t"]).first, "cine.500t")
    }

    func testSharpnessAndDuplicateHash() {
        var sharp = [UInt8](repeating: 0, count: 64 * 64), flat = [UInt8](repeating: 128, count: 64 * 64)
        for y in 0..<64 { for x in 0..<64 where (x / 4 + y / 4) % 2 == 0 { sharp[y * 64 + x] = 255 } }
        XCTAssertGreaterThan(SceneIntelligence.sharpness(luma: sharp, width: 64, height: 64), 1000)
        XCTAssertEqual(SceneIntelligence.sharpness(luma: flat, width: 64, height: 64), 0)
        flat[0] = 1
        let a = (0..<72).map { UInt8(($0 * 37) % 251) }
        var b = a; b[5] = b[5] &+ 1
        XCTAssertLessThanOrEqual(SceneIntelligence.hammingDistance(SceneIntelligence.differenceHash(luma9x8: a), SceneIntelligence.differenceHash(luma9x8: b)), 2)
        XCTAssertGreaterThan(SceneIntelligence.hammingDistance(SceneIntelligence.differenceHash(luma9x8: a), SceneIntelligence.differenceHash(luma9x8: a.reversed())), 8)
    }

    // MARK: Night sight

    func testNightSightStepsUpOnlyNearMaximumISO() {
        XCTAssertEqual(NightSight.nextLevel(current: 0, isoFraction: 0.5), 0)
        XCTAssertEqual(NightSight.nextLevel(current: 0, isoFraction: 0.85), 1)
        XCTAssertEqual(NightSight.nextLevel(current: 1, isoFraction: 0.95), 2)
        XCTAssertEqual(NightSight.nextLevel(current: 2, isoFraction: 1.0), 2)
    }

    func testNightSightDoesNotFlickerBetweenLevels() {
        // Stepping down shortens the exposure, so ISO rises by the ratio of the two frame times.
        // If that rise could reach the step-up threshold the level would bounce for ever.
        let normal = 1.0 / 30.0
        for level in 1...NightSight.maxLevel {
            let here = NightSight.frameSeconds(level: level)!
            let below = NightSight.frameSeconds(level: level - 1) ?? normal
            var iso = 0.0
            // Walk up to the highest ISO that still steps down.
            while NightSight.nextLevel(current: level, isoFraction: iso) != level { iso += 0.001 }
            let justDropped = iso - 0.001
            XCTAssertGreaterThan(justDropped, 0)
            XCTAssertLessThan(justDropped * here / below, 0.8, "level \(level) would bounce")
        }
        XCTAssertEqual(NightSight.nextLevel(current: 2, isoFraction: 0.1), 1)
        XCTAssertEqual(NightSight.nextLevel(current: 1, isoFraction: 0.05), 0)
        XCTAssertEqual(NightSight.nextLevel(current: 1, isoFraction: 0.4), 1)
    }

    func testNightSightLevelsGetSlowerAndBlendLess() {
        XCTAssertNil(NightSight.frameSeconds(level: 0))
        XCTAssertLessThan(NightSight.frameSeconds(level: 1)!, NightSight.frameSeconds(level: 2)!)
        XCTAssertEqual(NightSight.frameBlend(level: 0), 0)
        XCTAssertGreaterThan(NightSight.frameBlend(level: 1), NightSight.frameBlend(level: 2))
    }

    // MARK: Invitation PIN

    func testInvitePINCleansAndValidates() {
        XCTAssertEqual(InvitePIN.clean("482 915"), "482915")
        XCTAssertEqual(InvitePIN.clean("12-34-56-78"), "123456")
        XCTAssertEqual(InvitePIN.clean("١٢٣٤٥٦"), "", "only ASCII digits count")
        XCTAssertTrue(InvitePIN.isValid("000000"))
        XCTAssertFalse(InvitePIN.isValid("12345"))
        XCTAssertFalse(InvitePIN.isValid("12345a"))
        XCTAssertEqual(InvitePIN.display("482915"), "482 915")
        XCTAssertEqual(InvitePIN.display("48"), "48")
    }

    // MARK: Night calibration (numbers from Tools/NightBench on public low-light photographs)

    func testSceneEVSeparatesNightFromDay() throws {
        // f/1.78, 1/30 s, ISO 1600: a lit street at night.
        let night = try XCTUnwrap(SceneIntelligence.sceneEV100(iso: 1600, shutterSeconds: 1.0 / 30, aperture: 1.78))
        XCTAssertEqual(night, 2.57, accuracy: 0.02)
        // f/1.78, 1/2000 s, ISO 50: sun.
        let day = try XCTUnwrap(SceneIntelligence.sceneEV100(iso: 50, shutterSeconds: 1.0 / 2000, aperture: 1.78))
        XCTAssertGreaterThan(day, 13)
        // Exposure compensation is taken out: the scene did not get brighter.
        XCTAssertEqual(SceneIntelligence.sceneEV100(iso: 1600, shutterSeconds: 1.0 / 60, aperture: 1.78, bias: -1)!, night, accuracy: 0.02)
        XCTAssertNil(SceneIntelligence.sceneEV100(iso: 0, shutterSeconds: 0.01, aperture: 1.78))
    }

    func testNightIsDetectedFromSceneLightEvenWhenThePictureIsBright() {
        // The phone brightened a night street to a mid-grey picture: statistics alone say "general".
        let brightened = histogram(110)
        XCTAssertEqual(SceneIntelligence.classify(labels: [:], faceCount: 0, histogram: brightened, colorTemperature: nil, hourOfDay: 22), .general)
        XCTAssertEqual(SceneIntelligence.classify(labels: [:], faceCount: 0, histogram: brightened, colorTemperature: nil, hourOfDay: 22, sceneEV: 2.5), .night)
        // A dark subject in daylight is not night.
        XCTAssertNotEqual(SceneIntelligence.classify(labels: [:], faceCount: 0, histogram: histogram(10), colorTemperature: nil, hourOfDay: 13, sceneEV: 12), .night)
        // A lamp-lit room is an interior, not night.
        XCTAssertEqual(SceneIntelligence.classify(labels: [:], faceCount: 0, histogram: brightened, colorTemperature: 2900, hourOfDay: 21, sceneEV: 6), .tungstenInterior)
        // Faces still win.
        XCTAssertEqual(SceneIntelligence.classify(labels: [:], faceCount: 1, histogram: brightened, colorTemperature: nil, hourOfDay: 22, sceneEV: 1), .portrait)
    }

    func testNightCalibrationScalesWithDarkness() {
        let c = NightCalibration.standard
        XCTAssertEqual(c.strength(meanLuma: 0.02), 1, accuracy: 1e-9)
        XCTAssertEqual(c.strength(meanLuma: 0.5), 0, accuracy: 1e-9)
        XCTAssertLessThan(c.strength(meanLuma: 0.15), 1)
        XCTAssertGreaterThan(c.strength(meanLuma: 0.15), 0)
        let dark = c.edits(meanLuma: 0.03)
        XCTAssertGreaterThan(dark.shadows, 0)
        XCTAssertLessThanOrEqual(dark.shadowDensity, 0)
        XCTAssertEqual(c.edits(meanLuma: 0.6), EditParameters())
        // Only night scenes are adapted.
        XCTAssertEqual(SceneIntelligence.autoEdits(for: .street, histogram: histogram(10)), EditParameters())
        XCTAssertNotEqual(SceneIntelligence.autoEdits(for: .night, histogram: histogram(10)), EditParameters())
    }

    func testNightAdaptationFollowsTheLightWhenExposureBrightensThePicture() {
        // Auto exposure makes a night RAW look nearly normal; the measured light still says night.
        let c = NightCalibration.standard
        XCTAssertEqual(c.strength(meanLuma: 0.3), 0, accuracy: 1e-9)
        XCTAssertEqual(c.strength(meanLuma: 0.3, sceneEV: 1.5), 1, accuracy: 1e-9)
        let dusk = c.strength(meanLuma: 0.3, sceneEV: 4.5)
        XCTAssertGreaterThan(dusk, 0); XCTAssertLessThan(dusk, 1)
        // Bright light never undoes what a dark picture asks for, and an unknown exposure changes nothing.
        XCTAssertEqual(c.strength(meanLuma: 0.02, sceneEV: 9), 1, accuracy: 1e-9)
        XCTAssertEqual(c.strength(meanLuma: 0.15, sceneEV: nil), c.strength(meanLuma: 0.15), accuracy: 1e-12)
        XCTAssertEqual(c.strength(meanLuma: 0.3, sceneEV: .nan), 0, accuracy: 1e-9)
        let lit = histogram(80)
        XCTAssertEqual(SceneIntelligence.autoEdits(for: .night, histogram: lit, sceneEV: 8), SceneIntelligence.autoEdits(for: .night, histogram: lit))
        XCTAssertGreaterThan(SceneIntelligence.autoEdits(for: .night, histogram: lit, sceneEV: 2).shadows,
                             SceneIntelligence.autoEdits(for: .night, histogram: lit).shadows)
        XCTAssertEqual(SceneIntelligence.autoEdits(for: .street, histogram: lit, sceneEV: 1), EditParameters())
    }

    func testNightAdaptationKeepsShadowsTheFilmWouldCrush() throws {
        let film = try XCTUnwrap(ProfileLibrary.profile(id: SceneIntelligence.recommendedProfiles(for: .night)[0]))
        let plain = LookLUT.bake(ResolvedLook(profile: film, edits: EditParameters()), source: .displayReferred, size: 33, gamut: .sRGB)
        let adapted = LookLUT.bake(ResolvedLook(profile: film, edits: SceneIntelligence.autoEdits(for: .night, histogram: histogram(10))),
                                   source: .displayReferred, size: 33, gamut: .sRGB)
        let toRec2020 = RGBSpace.sRGB.matrix(to: .rec2020)
        // Two dark greys a night photograph is made of (display-linear 0.4% and 1.5%: sRGB 13 and 32).
        for v in [0.004, 0.015] {
            let input = toRec2020 * Vec3(v)
            let p = RGBSpace.rec2020.luminanceWeights.dot(plain.sample(input))
            let a = RGBSpace.rec2020.luminanceWeights.dot(adapted.sample(input))
            XCTAssertGreaterThan(a, p, "adaptation must lift \(v)")
            XCTAssertGreaterThan(a, v * 0.6, "adaptation must keep \(v) out of black")
        }
        // Lit areas get brighter, as finished night photographs are (public Night mode winners and
        // HDR+ results sit around L* 67 at the 95th percentile, the film alone around 54), but stay
        // well short of white.
        let mid = toRec2020 * Vec3(0.4)
        let pm = RGBSpace.rec2020.luminanceWeights.dot(plain.sample(mid))
        let am = RGBSpace.rec2020.luminanceWeights.dot(adapted.sample(mid))
        XCTAssertGreaterThan(am, pm)
        XCTAssertLessThan(am, pm * 1.6)
        XCTAssertLessThan(am, 0.8)
    }
}

final class ExportDefaultsTests: XCTestCase {
    func testDefaultsSaveThePairAndSendHEICAtFullSize() {
        let s = ExportSettings()
        XCTAssertEqual(s.format, .rawPlusRendered)
        XCTAssertEqual(s.sendFormat, .heic)
        XCTAssertEqual(s.size, .full)
        XCTAssertEqual(s.forSending.format, .heic)
    }

    func testOlderSavedSettingsMoveToTheNewDefaultsButKeepPrivacy() throws {
        let old = #"{"format":"jpeg","colorSpace":"sRGB","quality":0.8,"deepColor":false,"includeMetadata":false,"includeLocation":false,"namePattern":"X_{seq}"}"#
        let s = try JSONDecoder().decode(ExportSettings.self, from: Data(old.utf8))
        XCTAssertEqual(s.format, .rawPlusRendered)
        XCTAssertEqual(s.sendFormat, .heic)
        XCTAssertEqual(s.size, .full)
        XCTAssertEqual(s.colorSpace, .sRGB)
        XCTAssertFalse(s.includeMetadata)
        XCTAssertEqual(s.namePattern, "X_{seq}")
    }

    func testNewSettingsRoundTrip() throws {
        var s = ExportSettings(); s.format = .tiff; s.sendFormat = .jpeg; s.size = .longEdge(3000)
        let back = try JSONDecoder().decode(ExportSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }
}
