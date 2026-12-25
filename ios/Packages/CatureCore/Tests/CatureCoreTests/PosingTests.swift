import XCTest
@testable import CatureCore

final class PosingTests: XCTestCase {
    func testAStandingFigureHasHumanProportions() {
        let s = PoseFigure().skeleton
        let head = s[.head]!, la = s[.leftAnkle]!, ra = s[.rightAnkle]!
        // Feet near the floor, head near the top of its height.
        XCTAssertEqual(la.y, 0.94, accuracy: 0.03)
        XCTAssertEqual(ra.y, 0.94, accuracy: 0.03)
        XCTAssertLessThan(head.y, 0.94 - 0.8 * 0.8)
        // Facing the camera: the figure's left side is on the right of the picture.
        XCTAssertGreaterThan(s[.leftShoulder]!.x, s[.rightShoulder]!.x)
        XCTAssertGreaterThan(s[.leftHip]!.x, s[.rightHip]!.x)
    }

    func testLimbAnglesFollowTheConvention() {
        var f = PoseFigure()
        f.leftUpperArm = 180      // straight up
        f.rightUpperArm = -90     // straight out to the left of the picture
        let s = f.skeleton
        XCTAssertEqual(abs(Limb.leftUpperArm.angle(in: s)!), 180, accuracy: 0.001)
        XCTAssertEqual(Limb.rightUpperArm.angle(in: s)!, -90, accuracy: 0.001)
        XCTAssertLessThan(s[.leftElbow]!.y, s[.leftShoulder]!.y)
    }

    func testLeaningRightMovesTheShouldersRight() {
        var f = PoseFigure(); f.torso = 15
        let s = f.skeleton
        XCTAssertGreaterThan(s[.neck]!.x, s.hipCentre!.x)
    }

    func testEveryBuiltInPoseFitsTheFrameAndHasSteps() {
        XCTAssertGreaterThanOrEqual(PoseLibrary.all.count, 40)
        XCTAssertEqual(Set(PoseLibrary.all.map(\.id)).count, PoseLibrary.all.count, "Pose ids must be unique")
        for pose in PoseLibrary.all {
            XCTAssertFalse(pose.steps.isEmpty, pose.id)
            XCTAssertLessThanOrEqual(pose.steps.count, 4, pose.id)
            XCTAssertEqual(pose.figures.count, pose.category == .two ? 2 : (pose.category == .group ? pose.figures.count : 1), pose.id)
            for s in pose.figures {
                XCTAssertEqual(s.joints.count, BodyJoint.allCases.count, pose.id)
                let b = s.bounds!
                XCTAssertGreaterThan(b.minX, -0.02, pose.id); XCTAssertLessThan(b.maxX, Pose.frameWidth + 0.02, pose.id)
                XCTAssertGreaterThan(b.minY, -0.02, pose.id); XCTAssertLessThan(b.maxY, 1.02, pose.id)
            }
        }
        for c in Pose.Category.allCases {
            XCTAssertGreaterThanOrEqual(PoseLibrary.all.filter { $0.category == c }.count, 5, "\(c) needs a choice")
        }
        XCTAssertTrue(PoseLibrary.all.filter { $0.category == .group }.allSatisfy { (3...5).contains($0.people) })
    }

    func testAPerfectMatchScoresOne() {
        let target = PoseLibrary.pose(id: "hand-on-hip")!.figures[0]
        let m = PoseMatcher.match(target: target, actual: target)!
        XCTAssertEqual(m.score, 1, accuracy: 1e-9)
        XCTAssertNil(m.hint)
    }

    func testWhereYouStandAndHowBigYouAreDoNotMatter() {
        var f = PoseFigure(); f.leftUpperArm = 42; f.leftForearm = -62
        let target = f.skeleton
        f.x = 0.2; f.height = 0.5; f.floor = 0.7
        XCTAssertEqual(PoseMatcher.match(target: target, actual: f.skeleton)!.score, 1, accuracy: 1e-9)
    }

    func testALoweredArmIsToldToRise() {
        let target = PoseLibrary.pose(id: "wave")!.figures[0]
        var f = PoseFigure()   // arms down
        f.rightUpperArm = -10; f.rightForearm = -4
        let m = PoseMatcher.match(target: target, actual: f.skeleton)!
        XCTAssertLessThan(m.score, 0.85)
        XCTAssertEqual(m.worst, .leftUpperArm)
        XCTAssertEqual(m.hint, "Raise your left arm")
    }

    func testARaisedArmIsToldToLower() {
        let target = PoseFigure().skeleton
        var f = PoseFigure(); f.rightUpperArm = -150; f.rightForearm = -170
        let m = PoseMatcher.match(target: target, actual: f.skeleton)!
        XCTAssertEqual(m.hint, "Lower your right arm")
    }

    func testLeaningIsNamedFromThePersonsOwnSide() {
        var t = PoseFigure(); t.torso = 32   // shoulders towards the right of the picture: the person's left
        let m = PoseMatcher.match(target: t.skeleton, actual: PoseFigure().skeleton)!
        XCTAssertEqual(m.hint, "Lean to your left")
        // Mirrored, the same lean is towards the person's right.
        let mt = t.skeleton.mirrored(around: Pose.frameWidth / 2)
        let ma = PoseFigure().skeleton.mirrored(around: Pose.frameWidth / 2)
        XCTAssertEqual(PoseMatcher.match(target: mt, actual: ma)!.hint, "Lean to your left")
    }

    func testMissingLimbsAreSkippedButTooFewIsNoMatch() {
        let target = PoseFigure().skeleton
        var partial = target
        for j in [BodyJoint.leftKnee, .rightKnee, .leftAnkle, .rightAnkle] { partial.joints[j] = nil }
        XCTAssertEqual(PoseMatcher.match(target: target, actual: partial)!.score, 1, accuracy: 1e-9)
        var headOnly = Skeleton([.head: BodyPoint(0.3, 0.1), .neck: BodyPoint(0.3, 0.2)])
        headOnly.joints[.leftShoulder] = BodyPoint(0.35, 0.22)
        XCTAssertNil(PoseMatcher.match(target: target, actual: headOnly))
    }

    func testGroupsWaitForEveryoneAndPairLeftToRight() {
        let pose = PoseLibrary.pose(id: "side-hug")!
        let one = PoseMatcher.match(pose: pose.figures, people: [pose.figures[0]])
        XCTAssertEqual(one, .waiting(have: 1, need: 2))
        // Given in the wrong order, the people are still paired by where they stand.
        let both = PoseMatcher.match(pose: pose.figures, people: [pose.figures[1], pose.figures[0]])
        XCTAssertEqual(both.score ?? 0, 1, accuracy: 1e-9)
    }

    func testAGroupHintSaysWhoItIsFor() {
        let pose = PoseLibrary.pose(id: "group-celebrate-3")!
        var people = pose.figures
        var lazy = PoseFigure(); lazy.height = 0.6; lazy.x = pose.figures[2].hipCentre!.x
        people[2] = lazy.skeleton
        guard case .matched(_, _, let hint) = PoseMatcher.match(pose: pose.figures, people: people) else { return XCTFail() }
        XCTAssertEqual(hint, "On the right: raise your left arm")
    }

    func testMirroringFlipsSidesInThePictureButKeepsNames() {
        let s = PoseLibrary.pose(id: "wave")!.figures[0]
        let m = s.mirrored(around: Pose.frameWidth / 2)
        XCTAssertLessThan(m[.leftShoulder]!.x, m[.rightShoulder]!.x)
        XCTAssertEqual(m[.leftWrist]!.y, s[.leftWrist]!.y, accuracy: 1e-12)
        XCTAssertEqual(s.swappingSides()[.rightWrist], s[.leftWrist])
    }

    func testAPhotoBecomesACustomPose() {
        var f = PoseFigure(); f.x = 0.9; f.height = 1.6; f.floor = 1.9; f.leftUpperArm = 120
        let pose = Pose.custom(id: "mine", name: "Mine", people: [f.skeleton])!
        XCTAssertTrue(pose.isCustom)
        XCTAssertEqual(pose.category, .standing)
        let b = pose.figures[0].bounds!
        XCTAssertGreaterThanOrEqual(b.minX, 0); XCTAssertLessThanOrEqual(b.maxX, Pose.frameWidth + 1e-9)
        XCTAssertGreaterThanOrEqual(b.minY, 0); XCTAssertLessThanOrEqual(b.maxY, 1 + 1e-9)
        // Same pose, just moved and scaled.
        XCTAssertEqual(PoseMatcher.match(target: f.skeleton, actual: pose.figures[0])!.score, 1, accuracy: 1e-9)
        XCTAssertNil(Pose.custom(id: "x", name: "x", people: []))
        // Round-trips as JSON for saving.
        let data = try! JSONEncoder().encode(pose)
        XCTAssertEqual(try! JSONDecoder().decode(Pose.self, from: data), pose)
    }

    func testSearchLooksAtNameKindAndSteps() {
        let p = PoseLibrary.pose(id: "chair-knees-together")!
        XCTAssertTrue(p.matches("knees"))
        XCTAssertTrue(p.matches("seated feet"))
        XCTAssertFalse(p.matches("jump"))
    }
}

final class VoiceDirectorTests: XCTestCase {
    func testKeysAreStableAndShort() {
        XCTAssertEqual(VoiceLine.key("Raise your left arm"), "raise-your-left-arm")
        XCTAssertEqual(VoiceLine.key("  Sit with your knees together, feet flat. "), "sit-with-your-knees-together-feet-flat")
        XCTAssertEqual(VoiceLine.keys(forHint: "On the left: raise your left arm"), ["on-the-left", "raise-your-left-arm"])
        XCTAssertLessThanOrEqual(VoiceLine.key(String(repeating: "word ", count: 40)).count, 60)
        XCTAssertFalse(VoiceLine.key(String(repeating: "word ", count: 40)).hasSuffix("-"))
    }

    func testEveryLineTheGuideCanSayIsRecorded() {
        let recorded = Set(VoiceCatalog.recorded)
        var needed = PoseMatcher.allHints + PoseMatcher.allPositions
        needed += PoseLibrary.all.flatMap(\.steps)
        needed += ["Match the figure.", "Hold still for a moment.", "Everyone match a figure, left to right."]
        for text in needed { XCTAssertTrue(recorded.contains(VoiceLine.key(text)), "No recording for “\(text)”") }
        let fixed = [VoiceLine.intro, VoiceLine.stepIn, VoiceLine.everyoneIn] + VoiceLine.holdIt + VoiceLine.perfect + VoiceLine.nearly + VoiceLine.gotIt
        for k in fixed { XCTAssertTrue(recorded.contains(k), k) }
    }

    func testStartReadsTheIntroAndFirstStep() {
        var d = VoiceDirector(matchedAt: 0.86)
        XCTAssertEqual(d.started(firstStep: "Sit up tall."), [.say("intro"), .say("sit-up-tall")])
    }

    func testAHintWaitsToSettleAndIsNotRepeatedSoon() {
        var d = VoiceDirector(matchedAt: 0.86)
        _ = d.started(firstStep: nil)
        let h = "Raise your left arm"
        XCTAssertEqual(d.update(now: 10, score: 0.5, hint: h, waiting: false, group: false, speaking: false), [])
        XCTAssertEqual(d.update(now: 11, score: 0.5, hint: h, waiting: false, group: false, speaking: false), [.say("raise-your-left-arm")])
        XCTAssertEqual(d.update(now: 14, score: 0.5, hint: h, waiting: false, group: false, speaking: false), [])
        XCTAssertEqual(d.update(now: 18.5, score: 0.5, hint: h, waiting: false, group: false, speaking: false), [.say("raise-your-left-arm")])
    }

    func testNeverTalksOverItself() {
        var d = VoiceDirector(matchedAt: 0.86)
        _ = d.update(now: 0, score: 0.5, hint: "Lower your right arm", waiting: false, group: false, speaking: false)
        XCTAssertEqual(d.update(now: 5, score: 0.5, hint: "Lower your right arm", waiting: false, group: false, speaking: true), [])
    }

    func testPerfectChimesOnceWithPraise() {
        var d = VoiceDirector(matchedAt: 0.86)
        XCTAssertEqual(d.update(now: 0, score: 0.88, hint: nil, waiting: false, group: false, speaking: false), [.say("hold-1")])
        let cues = d.update(now: 0.5, score: 0.975, hint: nil, waiting: false, group: false, speaking: true)
        XCTAssertEqual(cues.first, .chime)
        XCTAssertEqual(cues.count, 2)
        // A wobble just under 97 % doesn't chime again.
        XCTAssertEqual(d.update(now: 1, score: 0.95, hint: nil, waiting: false, group: false, speaking: false), [])
        XCTAssertEqual(d.update(now: 1.5, score: 0.98, hint: nil, waiting: false, group: false, speaking: false), [])
        // Clearly off and back again: it chimes again.
        _ = d.update(now: 2, score: 0.9, hint: nil, waiting: false, group: false, speaking: false)
        XCTAssertEqual(d.update(now: 3, score: 0.99, hint: nil, waiting: false, group: false, speaking: false).first, .chime)
    }

    func testGroupHintsSayWhoThenWhat() {
        var d = VoiceDirector(matchedAt: 0.86)
        let h = "In the middle: bring your right knee in"
        _ = d.update(now: 0, score: 0.6, hint: h, waiting: false, group: true, speaking: false)
        XCTAssertEqual(d.update(now: 1, score: 0.6, hint: h, waiting: false, group: true, speaking: false),
                       [.say("in-the-middle"), .say("bring-your-right-knee-in")])
    }

    func testAsksPeopleIntoTheFrame() {
        var d = VoiceDirector(matchedAt: 0.86)
        _ = d.update(now: 0, score: nil, hint: nil, waiting: true, group: true, speaking: false)
        XCTAssertEqual(d.update(now: 1, score: nil, hint: nil, waiting: true, group: true, speaking: false), [.say("everyone-in")])
    }

    func testEncouragesWhenClose() {
        var d = VoiceDirector(matchedAt: 0.86)
        XCTAssertEqual(d.update(now: 0, score: 0.8, hint: nil, waiting: false, group: false, speaking: false), [.say("nearly-1")])
    }
}
