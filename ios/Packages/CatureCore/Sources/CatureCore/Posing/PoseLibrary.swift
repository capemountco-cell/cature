import Foundation

/// The poses that come with Silver. Every figure is built from a few angles (`PoseFigure`), so the
/// library is a few kilobytes of numbers and words, drawn on the iPhone, and works offline.
///
/// Reminder of the angle convention: 0 hangs straight down, 180 points straight up; positive turns
/// towards the right of the picture, which is the figure's own left side (it faces the camera).
public enum PoseLibrary {
    public static let all: [Pose] = standing + seated + mirror + two + group

    /// The poses people use most right now, on social feeds and in advertising, in that order.
    public static let popular: [String] = [
        "laugh-candid", "wall-lean", "over-the-shoulder", "walking-stride", "coffee-walk", "peace-sign", "heart-hands",
        "three-quarter-turn", "s-curve", "hand-on-hip", "leg-over-leg", "mirror-classic", "mirror-peace", "hand-over-face",
        "twirl", "sunglasses-touch", "side-hug", "hand-in-hand", "couple-heart-hands", "group-walk-linked", "group-peace-3",
        "chair-crossed-legs", "squat-elbows", "hug-knees",
    ]

    public static func pose(id: String) -> Pose? { all.first { $0.id == id } }

    // MARK: Building blocks

    private typealias Tweak = (inout PoseFigure) -> Void

    private static func figure(_ tweaks: Tweak...) -> PoseFigure {
        var f = PoseFigure()
        for t in tweaks { t(&f) }
        return f
    }

    private static func pose(_ id: String, _ name: String, _ category: Pose.Category, _ steps: [String], _ figures: [PoseFigure]) -> Pose {
        var skeletons = figures.map(\.skeleton)
        // Wide arms or a long row can reach past the edge: shrink the whole pose until it fits.
        let points = skeletons.flatMap { $0.joints.values }
        let margin = 0.02
        if points.contains(where: { $0.x < margin || $0.x > Pose.frameWidth - margin || $0.y < margin || $0.y > 1 - margin }) {
            skeletons = Pose.fitGroup(skeletons, width: Pose.frameWidth, margin: margin + 0.01, maxScale: 1)
        }
        return Pose(id: id, name: name, category: category, steps: steps, figures: skeletons)
    }

    /// Several figures side by side, evenly spaced across the frame.
    private static func row(_ count: Int, height: Double, floor: Double = 0.95, span: Double = Pose.frameWidth * 0.78,
                            _ each: (Int, inout PoseFigure) -> Void) -> [PoseFigure] {
        let start = (Pose.frameWidth - span) / 2
        return (0..<count).map { i in
            var f = PoseFigure()
            f.height = height; f.floor = floor
            f.x = count == 1 ? Pose.frameWidth / 2 : start + span * Double(i) / Double(count - 1)
            each(i, &f)
            return f
        }
    }

    // Arms
    private static let armsLoose: Tweak = { $0.leftUpperArm = 10; $0.leftForearm = 6; $0.rightUpperArm = -10; $0.rightForearm = -6 }
    private static let leftHandOnHip: Tweak = { $0.leftUpperArm = 42; $0.leftForearm = -62 }
    private static let rightHandOnHip: Tweak = { $0.rightUpperArm = -42; $0.rightForearm = 62 }
    private static let armsCrossed: Tweak = { $0.leftUpperArm = 24; $0.leftForearm = -98; $0.rightUpperArm = -24; $0.rightForearm = 98 }
    private static let handsInPockets: Tweak = { $0.leftUpperArm = 20; $0.leftForearm = -24; $0.rightUpperArm = -20; $0.rightForearm = 24 }
    private static let leftHandInHair: Tweak = { $0.leftUpperArm = 150; $0.leftForearm = -122 }
    private static let rightHandShadesEyes: Tweak = { $0.rightUpperArm = -140; $0.rightForearm = 100 }
    /// Right hand holding a phone up in front of the face, for mirror selfies.
    private static let phoneUp: Tweak = { $0.rightUpperArm = -28; $0.rightForearm = 168 }
    private static let handsOnKnees: Tweak = { $0.leftUpperArm = 14; $0.leftForearm = -18; $0.rightUpperArm = -14; $0.rightForearm = 18 }

    // Legs
    private static let weightOnLeft: Tweak = { $0.torso = -3; $0.leftThigh = -5; $0.leftShin = 0; $0.rightThigh = 9; $0.rightShin = -7 }
    private static let crossedAnkles: Tweak = { $0.leftThigh = -5; $0.leftShin = -11; $0.rightThigh = 5; $0.rightShin = 10 }
    private static let wideStance: Tweak = { $0.leftThigh = 14; $0.leftShin = 4; $0.rightThigh = -14; $0.rightShin = -4 }
    /// On a chair, facing the camera: thighs point at the lens, so they look short.
    /// Side-on, which reads clearly as sitting: thighs level towards the left of the picture, shins down.
    private static let onChair: Tweak = {
        $0.turn = 0.35; $0.torso = 4; $0.drop = 0.25
        $0.leftThigh = -84; $0.leftThighLength = 0.95; $0.leftShin = -4
        $0.rightThigh = -80; $0.rightThighLength = 0.95; $0.rightShin = 2
    }
    private static let squat: Tweak = {
        $0.drop = 0.3
        $0.leftThigh = 58; $0.leftThighLength = 0.5; $0.leftShin = -6
        $0.rightThigh = -58; $0.rightThighLength = 0.5; $0.rightShin = 6
    }
    private static let crossLeggedFloor: Tweak = {
        $0.drop = 0.42
        $0.leftThigh = 78; $0.leftThighLength = 0.85; $0.leftShin = -100; $0.leftShinLength = 0.85
        $0.rightThigh = -78; $0.rightThighLength = 0.85; $0.rightShin = 100; $0.rightShinLength = 0.85
    }
    private static let strideLeft: Tweak = {
        $0.turn = 0.55
        $0.leftThigh = 16; $0.leftShin = 4; $0.rightThigh = -12; $0.rightShin = -22
        $0.leftUpperArm = -14; $0.leftForearm = -8; $0.rightUpperArm = 16; $0.rightForearm = 12
    }

    // MARK: Standing

    static let standing: [Pose] = [
        pose("easy-lean", "Easy lean", .standing,
             ["Shift your weight onto your left leg.", "Soften your right knee.", "Let your arms hang loose."],
             [figure(weightOnLeft, armsLoose)]),
        pose("hand-on-hip", "Hand on hip", .standing,
             ["Put your left hand on your hip, elbow out.", "Weight on your left leg.", "Chin slightly down."],
             [figure(weightOnLeft, leftHandOnHip, { $0.rightUpperArm = -8; $0.rightForearm = -4 })]),
        pose("both-hands-hips", "Both hands on hips", .standing,
             ["Feet a little wider than your hips.", "Both hands on your hips, elbows out.", "Stand tall."],
             [figure(wideStance, leftHandOnHip, rightHandOnHip)]),
        pose("shade-eyes", "Shade the eyes", .standing,
             ["Cross one knee softly in front.", "Shade your eyes with your right hand.", "Relax your other arm and look at the camera."],
             [figure(crossedAnkles, rightHandShadesEyes, { $0.leftUpperArm = 10; $0.leftForearm = 6 })]),
        pose("hair-touch", "Hand in hair", .standing,
             ["Weight on one leg.", "Run your left hand into your hair.", "Look just past the camera."],
             [figure(weightOnLeft, leftHandInHair, { $0.rightUpperArm = -10; $0.rightForearm = -4; $0.head = 6 })]),
        pose("hands-in-pockets", "Hands in pockets", .standing,
             ["Both hands in your front pockets.", "Weight on one leg.", "Shoulders down and easy."],
             [figure(weightOnLeft, handsInPockets)]),
        pose("arms-crossed", "Arms crossed", .standing,
             ["Feet hip-width apart.", "Fold your arms loosely.", "Small smile, chin level."],
             [figure(armsCrossed, { $0.leftThigh = 5; $0.rightThigh = -5 })]),
        pose("walking-stride", "Walking stride", .standing,
             ["Walk slowly towards the camera.", "Let your arms swing.", "Look ahead, not at the lens."],
             [figure(strideLeft)]),
        pose("crossed-ankles", "Crossed ankles", .standing,
             ["Cross your left ankle in front of your right.", "Hands loose at your sides.", "Lean your head a little."],
             [figure(crossedAnkles, armsLoose, { $0.head = -6 })]),
        pose("over-the-shoulder", "Over the shoulder", .standing,
             ["Turn your body away from the camera.", "Look back over your shoulder.", "Drop that shoulder a little."],
             [figure({ $0.turn = 0.35; $0.torso = 4; $0.head = -14 }, armsLoose)]),
        pose("wall-lean", "Lean on a wall", .standing,
             ["Lean your shoulders back on a wall.", "Bend your right knee and put that foot on the wall.", "Hands in your pockets."],
             [figure(handsInPockets, { $0.torso = 6; $0.leftThigh = -3; $0.rightThigh = 18; $0.rightShin = -26 })]),
        pose("hands-behind-head", "Hands behind head", .standing,
             ["Lace your fingers behind your head.", "Elbows wide.", "Weight on one leg."],
             [figure(weightOnLeft, { $0.leftUpperArm = 138; $0.leftForearm = -118; $0.rightUpperArm = -138; $0.rightForearm = 118 })]),
        pose("thinker", "The thinker", .standing,
             ["Fold your left arm across your waist.", "Rest your chin on your right hand.", "Look off to one side."],
             [figure({ $0.leftUpperArm = 20; $0.leftForearm = -96; $0.rightUpperArm = -16; $0.rightForearm = 160; $0.head = -5 })]),
        pose("jacket-over-shoulder", "Jacket over shoulder", .standing,
             ["Hook a jacket over your right shoulder.", "Other hand in your pocket.", "Weight on your left leg."],
             [figure(weightOnLeft, { $0.rightUpperArm = -160; $0.rightForearm = 30; $0.leftUpperArm = 20; $0.leftForearm = -24 })]),
        pose("collar-adjust", "Adjust the collar", .standing,
             ["Bring both hands up to your collar.", "Elbows in.", "Look down, then up at the last moment."],
             [figure({ $0.leftUpperArm = 26; $0.leftForearm = -158; $0.rightUpperArm = -26; $0.rightForearm = 158; $0.head = 4 })]),
        pose("watch-check", "Check the watch", .standing,
             ["Bring your left wrist across your chest.", "Touch the watch with your right hand.", "Glance down at it."],
             [figure({ $0.leftUpperArm = 18; $0.leftForearm = -92; $0.rightUpperArm = -16; $0.rightForearm = 112; $0.head = 8 })]),
        pose("wave", "Wave", .standing,
             ["Raise your left hand high.", "Open your palm to the camera.", "Big smile."],
             [figure({ $0.leftUpperArm = 140; $0.leftForearm = 176; $0.rightUpperArm = -10; $0.rightForearm = -4 })]),
        pose("stretch-up", "Reach up", .standing,
             ["Reach both arms up.", "Stretch onto your toes.", "Look up at your hands."],
             [figure({ $0.leftUpperArm = 168; $0.leftForearm = 174; $0.rightUpperArm = -168; $0.rightForearm = -174; $0.head = 0 })]),
        pose("power-stance", "Power stance", .standing,
             ["Feet wide.", "Fists on your hips.", "Chin up."],
             [figure(wideStance, leftHandOnHip, rightHandOnHip, { $0.leftThigh = 18; $0.rightThigh = -18 })]),
        pose("laugh-candid", "Mid-laugh", .standing,
             ["Think of something funny and really laugh.", "Bring one hand to your chest.", "Look down or away, not at the lens."],
             [figure(weightOnLeft, { $0.rightUpperArm = -20; $0.rightForearm = 122; $0.leftUpperArm = 10; $0.leftForearm = 6; $0.head = 7 })]),
        pose("peace-sign", "Peace sign", .standing,
             ["Raise a peace sign beside your face.", "Tilt your head towards your hand.", "Big smile."],
             [figure(weightOnLeft, { $0.leftUpperArm = 26; $0.leftForearm = -162; $0.rightUpperArm = -10; $0.rightForearm = -4; $0.head = 7 })]),
        pose("heart-hands", "Heart hands", .standing,
             ["Make a heart with both hands at your chest.", "Elbows out a little.", "Smile with your eyes."],
             [figure({ $0.leftUpperArm = 22; $0.leftForearm = -146; $0.rightUpperArm = -22; $0.rightForearm = 146; $0.leftThigh = 4; $0.rightThigh = -4 })]),
        pose("hand-over-face", "Hand over face", .standing,
             ["Bring one hand up over part of your face.", "Peek through your fingers.", "Relax your shoulders."],
             [figure(weightOnLeft, { $0.rightUpperArm = -14; $0.rightForearm = 166; $0.leftUpperArm = 10; $0.leftForearm = 6 })]),
        pose("three-quarter-turn", "Three-quarter turn", .standing,
             ["Turn your body halfway from the camera.", "Turn your face back to the lens.", "Hand on your front hip."],
             [figure(leftHandOnHip, { $0.turn = 0.55; $0.torso = 3; $0.head = -9; $0.rightUpperArm = -8; $0.rightForearm = -4; $0.leftThigh = -4; $0.rightThigh = 8; $0.rightShin = -6 })]),
        pose("s-curve", "S-curve", .standing,
             ["Push your hip out to one side.", "Let your shoulders tilt the other way.", "Soften the opposite knee."],
             [figure(armsLoose, { $0.torso = -7; $0.head = 6; $0.leftThigh = -8; $0.rightThigh = 12; $0.rightShin = -10 })]),
        pose("leg-over-leg", "Leg over leg", .standing,
             ["Cross one leg tightly over the other.", "Rest a hand on your hip.", "Stand tall, chin slightly up."],
             [figure(leftHandOnHip, { $0.leftThigh = -9; $0.leftShin = -14; $0.rightThigh = 6; $0.rightShin = 6; $0.rightUpperArm = -8; $0.rightForearm = -4 })]),
        pose("sunglasses-touch", "Sunglasses touch", .standing,
             ["Touch the edge of your sunglasses.", "Chin down a little.", "Look just over the lens."],
             [figure(weightOnLeft, { $0.leftUpperArm = 34; $0.leftForearm = -172; $0.rightUpperArm = -10; $0.rightForearm = -4; $0.head = 4 })]),
        pose("coffee-walk", "Coffee walk", .standing,
             ["Hold a cup at chest height.", "Walk slowly past the camera.", "Glance at the lens mid-step."],
             [figure(strideLeft, { $0.rightUpperArm = -12; $0.rightForearm = 112 })]),
        pose("back-pockets", "Look back", .standing,
             ["Turn your back to the camera.", "Hands in your back pockets.", "Look back over your shoulder."],
             [figure({ $0.turn = 0.3; $0.head = -16; $0.leftUpperArm = 14; $0.leftForearm = -12; $0.rightUpperArm = -14; $0.rightForearm = 12; $0.rightThigh = 6; $0.rightShin = -6 })]),
        pose("jump", "Jump", .standing,
             ["Count to three.", "Jump with your arms up.", "Tuck your feet under you."],
             [figure({ $0.floor = 0.86; $0.leftUpperArm = 150; $0.leftForearm = 160; $0.rightUpperArm = -150; $0.rightForearm = -160
                       $0.leftThigh = 34; $0.leftThighLength = 0.75; $0.leftShin = -28; $0.rightThigh = -34; $0.rightThighLength = 0.75; $0.rightShin = 28 })]),
        pose("twirl", "Twirl", .standing,
             ["Spin slowly on the spot.", "Let your arms float out.", "Look at the camera as you turn."],
             [figure({ $0.leftUpperArm = 100; $0.leftForearm = 96; $0.rightUpperArm = -100; $0.rightForearm = -96; $0.leftThigh = -6; $0.rightThigh = 14; $0.rightShin = -22; $0.head = 6 })]),
    ]

    // MARK: Seated

    static let seated: [Pose] = [
        pose("chair-knees-together", "Knees together", .seated,
             ["Sit with your knees together, feet flat.", "Hands resting on your knees.", "Sit up tall."],
             [figure(onChair, { $0.x = 0.45; $0.leftUpperArm = -12; $0.leftForearm = -30; $0.rightUpperArm = -16; $0.rightForearm = -34 })]),
        pose("chair-crossed-legs", "Crossed legs", .seated,
             ["Sit back in the chair.", "Cross your left leg over your right.", "Rest your hands on your top knee."],
             [figure(onChair, { $0.x = 0.45; $0.leftThigh = -70; $0.leftShin = 30; $0.leftUpperArm = -12; $0.leftForearm = -32; $0.rightUpperArm = -16; $0.rightForearm = -36 })]),
        pose("squat-elbows", "Elbows on knees", .seated,
             ["Crouch down, knees apart.", "Rest both elbows on your knees.", "Let your hands hang in front."],
             [figure(squat, { $0.leftUpperArm = 30; $0.leftForearm = -20; $0.rightUpperArm = -30; $0.rightForearm = 20 })]),
        pose("floor-cross-legged", "Cross-legged", .seated,
             ["Sit on the floor with your legs crossed.", "Hands on your knees.", "Shoulders relaxed."],
             [figure(crossLeggedFloor, { $0.leftUpperArm = 26; $0.leftForearm = 20; $0.rightUpperArm = -26; $0.rightForearm = -20 })]),
        pose("chair-backwards", "Chair turned round", .seated,
             ["Turn the chair round and sit astride it.", "Fold your arms on the back.", "Lean in a little."],
             [figure({ $0.drop = 0.2; $0.leftThigh = 40; $0.leftThighLength = 0.45; $0.rightThigh = -40; $0.rightThighLength = 0.45; $0.torso = 0 }, armsCrossed)]),
        pose("chair-lean-back", "Lean back", .seated,
             ["Sit back and lean on the chair's backrest.", "Stretch your legs out, ankles crossed.", "Rest your left arm on the back of the chair."],
             [figure({ $0.drop = 0.2; $0.torso = -9; $0.leftThigh = 40; $0.leftThighLength = 0.7; $0.leftShin = 52; $0.rightThigh = 34; $0.rightThighLength = 0.7; $0.rightShin = 48; $0.leftUpperArm = 62; $0.leftForearm = 28; $0.rightUpperArm = -10; $0.rightForearm = 30 })]),
        pose("steps-chin", "Chin on hands", .seated,
             ["Sit on a step with your knees up.", "Elbows on your knees.", "Rest your chin on your hands."],
             [figure({ $0.drop = 0.3; $0.leftThigh = 22; $0.leftThighLength = 0.55; $0.leftShin = -8; $0.rightThigh = -22; $0.rightThighLength = 0.55; $0.rightShin = 8; $0.leftUpperArm = -4; $0.leftForearm = -168; $0.rightUpperArm = 4; $0.rightForearm = 168 })]),
        pose("floor-side-sit", "Side sit", .seated,
             ["Sit on the floor, legs folded to your right.", "Lean on your left hand.", "Turn your face to the light."],
             [figure({ $0.drop = 0.4; $0.torso = 12; $0.leftUpperArm = 32; $0.leftForearm = 24; $0.rightUpperArm = -16; $0.rightForearm = 40; $0.leftThigh = -70; $0.leftThighLength = 0.9; $0.leftShin = 80; $0.rightThigh = -80; $0.rightThighLength = 0.9; $0.rightShin = 70 })]),
        pose("hug-knees", "Hug your knees", .seated,
             ["Sit on the floor and pull your knees up.", "Wrap your arms around your legs.", "Rest your chin on your knees."],
             [figure({ $0.drop = 0.42; $0.leftThigh = 168; $0.leftThighLength = 0.5; $0.leftShin = 4; $0.leftShinLength = 0.95
                       $0.rightThigh = -168; $0.rightThighLength = 0.5; $0.rightShin = -4; $0.rightShinLength = 0.95
                       $0.leftUpperArm = 16; $0.leftForearm = -96; $0.rightUpperArm = -16; $0.rightForearm = 96 })]),
    ]

    // MARK: Mirror selfies

    static let mirror: [Pose] = [
        pose("mirror-classic", "Mirror classic", .mirror,
             ["Hold the phone at chest height, in your right hand.", "Weight on one leg.", "Look at the phone's screen, not the mirror."],
             [figure(weightOnLeft, phoneUp, { $0.leftUpperArm = 10; $0.leftForearm = 6 })]),
        pose("mirror-hip", "Mirror, hand on hip", .mirror,
             ["Phone up in your right hand.", "Left hand on your hip.", "Pop your left knee."],
             [figure(weightOnLeft, phoneUp, leftHandOnHip)]),
        pose("mirror-squat", "Mirror squat", .mirror,
             ["Squat down, knees together.", "Rest your left elbow on your knee.", "Phone up in front of your face."],
             [figure(squat, phoneUp, { $0.leftThigh = 30; $0.rightThigh = -30; $0.leftUpperArm = 20; $0.leftForearm = -30 })]),
        pose("mirror-chair", "Mirror on a chair", .mirror,
             ["Sit with your knees together, feet flat.", "Phone up in your right hand.", "Rest the other hand on your knee, legs together."],
             [figure(onChair, phoneUp, { $0.x = 0.45; $0.leftUpperArm = -12; $0.leftForearm = -30 })]),
        pose("mirror-side", "Mirror side-on", .mirror,
             ["Turn side-on to the mirror.", "Step your front foot forward.", "Phone up, elbow in."],
             [figure(phoneUp, { $0.turn = 0.4; $0.torso = -4; $0.leftThigh = -10; $0.leftShin = 4; $0.leftUpperArm = 8; $0.leftForearm = 4 })]),
        pose("mirror-hair", "Mirror, hand in hair", .mirror,
             ["Phone up in your right hand.", "Left hand in your hair.", "Tilt your head towards the raised arm."],
             [figure(weightOnLeft, phoneUp, leftHandInHair, { $0.head = 8 })]),
        pose("mirror-peace", "Mirror peace sign", .mirror,
             ["Phone up in your right hand.", "Peace sign with your other hand.", "Pop one knee."],
             [figure(weightOnLeft, phoneUp, { $0.leftUpperArm = 30; $0.leftForearm = -160 })]),
    ]

    // MARK: Two people

    static let two: [Pose] = [
        pose("side-hug", "Side hug", .two,
             ["Stand side by side, close.", "Arm round each other's waist.", "Lean your heads in."],
             row(2, height: 0.72, span: 0.21) { i, f in
                 if i == 0 { f.leftUpperArm = 36; f.leftForearm = 82; f.rightUpperArm = -10; f.rightForearm = -4; f.head = 8 }
                 else { f.rightUpperArm = -36; f.rightForearm = -82; f.leftUpperArm = 10; f.leftForearm = 4; f.head = -8 }
             }),
        pose("back-hug", "Back hug", .two,
             ["One stands in front.", "The other hugs from behind, arms round the waist.", "Heads close together."],
             [figure({ $0.x = 0.36; $0.height = 0.7; $0.leftUpperArm = 18; $0.leftForearm = -60; $0.rightUpperArm = -18; $0.rightForearm = 60 }),
              figure({ $0.x = 0.41; $0.height = 0.76; $0.floor = 0.93; $0.head = -10; $0.leftUpperArm = 26; $0.leftForearm = -84; $0.rightUpperArm = -30; $0.rightForearm = 84 })]),
        pose("hand-in-hand", "Hand in hand", .two,
             ["Hold hands.", "Walk slowly towards the camera.", "Look at each other, not the lens."],
             row(2, height: 0.72) { i, f in
                 f.turn = 0.7
                 if i == 0 { f.leftUpperArm = 30; f.leftForearm = 26; f.rightUpperArm = -14; f.rightForearm = -8; f.leftThigh = 12; f.rightThigh = -10; f.rightShin = -18; f.head = 10 }
                 else { f.rightUpperArm = -30; f.rightForearm = -26; f.leftUpperArm = 14; f.leftForearm = 8; f.rightThigh = -12; f.leftThigh = 10; f.leftShin = 18; f.head = -10 }
             }),
        pose("forehead-touch", "Foreheads together", .two,
             ["Face each other.", "Rest your foreheads together.", "Hold each other's hands low."],
             [figure({ $0.x = 0.3; $0.height = 0.72; $0.turn = 0.3; $0.torso = 9; $0.head = 14; $0.leftUpperArm = 20; $0.leftForearm = 60 }),
              figure({ $0.x = 0.45; $0.height = 0.74; $0.floor = 0.95; $0.turn = 0.3; $0.torso = -9; $0.head = -14; $0.rightUpperArm = -20; $0.rightForearm = -60 })]),
        pose("back-to-back", "Back to back", .two,
             ["Stand back to back.", "Fold your arms.", "Both look at the camera."],
             row(2, height: 0.72) { i, f in
                 f.turn = 0.35
                 armsCrossed(&f)
                 f.x = i == 0 ? 0.31 : 0.44
             }),
        pose("arm-on-shoulder", "Arm on the shoulder", .two,
             ["Stand side by side.", "Left one rests an arm on the other's shoulder.", "Right one folds their arms."],
             row(2, height: 0.72) { i, f in
                 if i == 0 { f.leftUpperArm = 96; f.leftForearm = 84; f.rightUpperArm = -10; f.rightForearm = -4; weightOnLeft(&f) }
                 else { armsCrossed(&f) }
             }),
        pose("couple-heart-hands", "Heart above your heads", .two,
             ["Stand side by side, close.", "Each raise one arm and make half a heart.", "Join your hands above your heads."],
             row(2, height: 0.7, span: 0.24) { i, f in
                 if i == 0 { f.leftUpperArm = 152; f.leftForearm = -138; f.rightUpperArm = -10; f.rightForearm = -4; f.head = 6 }
                 else { f.rightUpperArm = -152; f.rightForearm = 138; f.leftUpperArm = 10; f.leftForearm = 4; f.head = -6 }
             }),
        pose("whisper", "Whisper", .two,
             ["Stand close, side by side.", "Whisper something in their ear.", "Listener: laugh and look at the camera."],
             row(2, height: 0.7, span: 0.22) { i, f in
                 if i == 0 { f.torso = 10; f.head = 10; f.leftUpperArm = 20; f.leftForearm = -150; f.rightUpperArm = -10; f.rightForearm = -4 }
                 else { f.head = -4; f.rightUpperArm = -20; f.rightForearm = 122; f.leftUpperArm = 10; f.leftForearm = 6 }
             }),
    ]

    // MARK: Groups

    static let group: [Pose] = [
        pose("group-linked-3", "Linked arms, three", .group,
             ["Stand in a line.", "Link arms with the people next to you.", "Cross your ankles and lean in."],
             row(3, height: 0.62) { i, f in
                 crossedAnkles(&f)
                 f.leftUpperArm = i == 2 ? 10 : 28; f.leftForearm = i == 2 ? 4 : -40
                 f.rightUpperArm = i == 0 ? -10 : -28; f.rightForearm = i == 0 ? -4 : 40
             }),
        pose("group-shoulders-4", "Arms on shoulders, four", .group,
             ["Stand close in a line.", "Arms over each other's shoulders.", "Everyone leans in a little."],
             row(4, height: 0.56) { i, f in
                 f.leftUpperArm = i == 3 ? 10 : 100; f.leftForearm = i == 3 ? 4 : 94
                 f.rightUpperArm = i == 0 ? -10 : -100; f.rightForearm = i == 0 ? -4 : -94
             }),
        pose("group-celebrate-3", "Celebrate, three", .group,
             ["Stand a step apart.", "Throw both arms up together.", "On three: jump or shout."],
             row(3, height: 0.6) { _, f in
                 f.leftUpperArm = 152; f.leftForearm = 164; f.rightUpperArm = -152; f.rightForearm = -164; wideStance(&f)
             }),
        pose("group-hips-5", "Hands on hips, five", .group,
             ["Stand in a line, shoulder to shoulder.", "Hands on hips, elbows touching.", "Middle one steps forward."],
             row(5, height: 0.5) { i, f in
                 leftHandOnHip(&f); rightHandOnHip(&f)
                 if i == 2 { f.height = 0.54; f.floor = 0.97 }
             }),
        pose("group-casual-4", "Easy line, four", .group,
             ["Stand in a loose line.", "Hands in pockets or arms crossed, mixed.", "Weight on one leg."],
             row(4, height: 0.56) { i, f in
                 weightOnLeft(&f)
                 if i % 2 == 0 { handsInPockets(&f) } else { armsCrossed(&f) }
             }),
        pose("group-walk-linked", "Walk together", .group,
             ["Link arms in a line.", "Walk towards the camera together.", "Laugh and keep walking."],
             row(4, height: 0.56) { i, f in
                 f.leftThigh = i % 2 == 0 ? 14 : -10; f.leftShin = i % 2 == 0 ? 4 : -16
                 f.rightThigh = i % 2 == 0 ? -10 : 14; f.rightShin = i % 2 == 0 ? -16 : 4
                 f.leftUpperArm = i == 3 ? 14 : 30; f.leftForearm = i == 3 ? 8 : -40
                 f.rightUpperArm = i == 0 ? -14 : -30; f.rightForearm = i == 0 ? -8 : 40
             }),
        pose("group-peace-3", "Peace signs, three", .group,
             ["Stand close in a line.", "Everyone raise a peace sign.", "Lean in and smile."],
             row(3, height: 0.62, span: 0.42) { i, f in
                 f.leftUpperArm = 26; f.leftForearm = -162; f.rightUpperArm = -10; f.rightForearm = -4
                 f.head = i == 0 ? 8 : (i == 2 ? -8 : 0); f.torso = i == 0 ? 4 : (i == 2 ? -4 : 0)
             }),
    ]
}
