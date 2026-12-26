import SwiftUI
import CatureCore

/// The figure over the picture. Kept apart from the controls so it can sit inside the viewfinder.
struct PoseLayer: View {
    @ObservedObject var coach: PoseCoach
    var frameSize: CGSize

    var body: some View {
        if coach.isActive {
            PoseGuideOverlay(figures: coach.shownFigures, offLimbs: coach.offLimbs,
                             matched: (coach.score ?? 0) >= PoseCoach.matchedAt, build: coach.build,
                             art: coach.pose.flatMap { PoseArt.image($0, coach.build) }, mirrored: coach.mirrorView,
                             frameSize: frameSize)
                .transition(.opacity)
        }
    }
}

/// What the posing guide puts on the camera, laid out round the picture: one pose bar above it
/// (name, step progress, change pose), one guide card inside its bottom edge (the step, Next, and how
/// close you are), and labelled Auto-shoot and Hope toggles below it. Nothing shows without a pose.
struct PosingHUD: View {
    @ObservedObject var coach: PoseCoach
    /// The camera frame's size, to find where the picture sits on screen.
    var frameSize: CGSize
    var topInset: CGFloat
    var bottomInset: CGFloat
    var onChoose: () -> Void

    private static let glass = Color(hex: 0x161618).opacity(0.78)
    private static let ink = Color(hex: 0xF5F3EF)
    private static let soft = Color(hex: 0xF5F3EF).opacity(0.66)
    private static let gold = Color(hex: 0xE9DCC0)
    private static let warm = Color(hex: 0xF0A868)

    private var perfect: Bool { (coach.score ?? 0) >= VoiceDirector.perfectAt }

    var body: some View {
        if let pose = coach.pose {
            // The outer reader keeps the safe area, so its insets are real; the inner one spans the
            // whole screen, like the picture, so the two line up.
            GeometryReader { outer in
            let safeTop = outer.safeAreaInsets.top, safeBottom = outer.safeAreaInsets.bottom
            GeometryReader { geo in
                let full = geo.size
                let pic = pictureRect(in: full)
                let bandTop = full.height - safeBottom - bottomInset
                ZStack(alignment: .topLeading) {
                    if perfect {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Self.gold, lineWidth: 2)
                            .shadow(color: Self.gold.opacity(0.45), radius: 14)
                            .frame(width: pic.width, height: pic.height)
                            .position(x: pic.midX, y: pic.midY)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                    poseBar(pose)
                        .padding(.horizontal, 12)
                        .frame(width: full.width)
                        .position(x: full.width / 2, y: max(safeTop + topInset + 26, pic.minY - 34))
                    if coach.holdProgress > 0 {
                        holdChip.position(x: pic.midX, y: pic.minY + 34).transition(.opacity)
                    }
                    // The card sits on the picture's bottom edge, growing upwards with its text.
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        guideCard(pose)
                    }
                    .frame(width: pic.width - 20, height: max(0, pic.height - 10))
                    .position(x: pic.midX, y: pic.midY - 5)
                    let gap = bandTop - pic.maxY
                    toggles
                        .position(x: full.width / 2, y: gap >= 56 ? pic.maxY + gap / 2 : pic.maxY + 30)
                }
                .frame(width: full.width, height: full.height)
            }
            .ignoresSafeArea()
            }
            .environment(\.colorScheme, .dark)
            .animation(.easeOut(duration: 0.2), value: coach.hint)
            .animation(.easeOut(duration: 0.25), value: perfect)
            .transition(.opacity)
        }
    }

    /// Where the picture sits: the camera frame fitted to the screen, less the black down each side.
    private func pictureRect(in size: CGSize) -> CGRect {
        let f = frameSize.width > 0 && frameSize.height > 0 ? frameSize : CGSize(width: 3, height: 4)
        let scale = min(size.width / f.width, size.height / f.height)
        let w = min(f.width * scale, size.width) - 20, h = f.height * scale
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    private func circleButton(_ icon: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(Self.ink)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Self.glass))
                .overlay(Circle().stroke(Color.white.opacity(0.09), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func poseBar(_ pose: Pose) -> some View {
        HStack(spacing: 10) {
            circleButton("xmark", label: "Stop posing", id: "poseClose") { Haptics.tap(); withAnimation { coach.stop() } }
            Button { Haptics.tap(); onChoose() } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        Text(pose.name).font(Theme.body(16, weight: .semibold)).foregroundStyle(Self.ink).lineLimit(1)
                        Spacer(minLength: 4)
                        if pose.steps.count > 1 {
                            Text("Step \(coach.step + 1) of \(pose.steps.count)")
                                .font(Theme.body(13)).foregroundStyle(Self.soft).lineLimit(1).monospacedDigit()
                        }
                    }
                    if pose.steps.count > 1 {
                        HStack(spacing: 5) {
                            ForEach(0..<pose.steps.count, id: \.self) { i in
                                Capsule().fill(perfect ? Self.gold : (i <= coach.step ? Self.ink : Color.white.opacity(0.22)))
                                    .frame(height: 3)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Capsule().fill(Self.glass))
                .overlay(Capsule().stroke(Color.white.opacity(0.09), lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Pose: \(pose.name)" + (pose.steps.count > 1 ? ", step \(coach.step + 1) of \(pose.steps.count)" : ""))
            .accessibilityHint("Choose another pose")
            .accessibilityIdentifier("poseName")
            circleButton("square.grid.2x2", label: "All poses", id: "poseAll") { Haptics.tap(); onChoose() }
        }
    }

    private func guideCard(_ pose: Pose) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let step = coach.currentStep {
                HStack(spacing: 12) {
                    Text(step).font(Theme.body(17, weight: .medium)).foregroundStyle(Self.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityHidden(true)
                    if pose.steps.count > 1 {
                        Button { Haptics.tick(); coach.nextStep() } label: {
                            Image(systemName: "chevron.right").font(.system(size: 16, weight: .semibold)).foregroundStyle(Self.ink)
                                .frame(width: 44, height: 44)
                                .background(Circle().fill(Color.white.opacity(0.12)))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Step \(coach.step + 1) of \(pose.steps.count): \(step)")
                        .accessibilityHint("Shows the next step")
                        .accessibilityIdentifier("poseStep")
                    }
                }
                .accessibilityElement(children: pose.steps.count > 1 ? .contain : .combine)
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            }
            status
        }
        .padding(.leading, 16).padding(.trailing, 14).padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Self.glass))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 1))
    }

    @ViewBuilder private var status: some View {
        if let score = coach.score {
            let pct = Int((score * 100).rounded())
            let tint = perfect ? Self.gold : Self.warm
            let label = coach.hint ?? (perfect ? "Perfect. Hold still" : "So close. Hold it there")
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(label).font(Theme.body(14, weight: .semibold)).foregroundStyle(perfect ? Self.gold : Self.ink)
                        .lineLimit(2)
                        .accessibilityIdentifier("poseHint")
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.14))
                            Capsule().fill(tint).frame(width: g.size.width * CGFloat(min(1, score)))
                            Rectangle().fill(Color.white.opacity(0.55)).frame(width: 2, height: 10)
                                .offset(x: g.size.width * CGFloat(VoiceDirector.perfectAt) - 1)
                        }
                    }
                    .frame(height: 6)
                }
                Text("\(pct)%").font(Theme.body(26, weight: .bold)).foregroundStyle(tint).monospacedDigit()
                    .frame(minWidth: 64, alignment: .trailing)
            }
            .animation(.easeOut(duration: 0.15), value: pct)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Match \(pct) percent. \(label)")
            .accessibilityIdentifier("poseMatch")
        } else {
            HStack(spacing: 10) {
                Circle().fill(Self.warm).frame(width: 10, height: 10)
                Text(coach.hint ?? "Looking for you").font(Theme.body(14, weight: .medium)).foregroundStyle(Self.ink)
                    .accessibilityIdentifier("poseHint")
            }
            .frame(minHeight: 22)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("poseMatch")
        }
    }

    private var holdChip: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.2), lineWidth: 3)
                Circle().trim(from: 0, to: CGFloat(coach.holdProgress))
                    .stroke(Self.gold, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            .frame(width: 22, height: 22)
            Text("Hold still").font(Theme.body(14, weight: .semibold)).foregroundStyle(Self.gold)
        }
        .padding(.leading, 10).padding(.trailing, 14).frame(minHeight: 40)
        .background(Capsule().fill(Self.glass))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Hold still, taking the photograph")
    }

    private func toggle(_ title: String, icon: String, on: Bool, id: String, hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                Text(title).font(Theme.body(15, weight: .semibold))
            }
            .foregroundStyle(on ? Self.gold : Self.soft)
            .padding(.leading, 12).padding(.trailing, 16).frame(minHeight: 44)
            .background(Capsule().fill(on ? Self.gold.opacity(0.13) : Self.glass))
            .overlay(Capsule().stroke(on ? Self.gold.opacity(0.5) : Color.white.opacity(0.12), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityHint(hint)
        .accessibilityIdentifier(id)
    }

    private var toggles: some View {
        HStack(spacing: 10) {
            toggle("Auto-shoot", icon: "timer", on: coach.shootWhenMatched, id: "poseAutoShoot",
                   hint: "Takes the photograph by itself once the pose is held for a moment") {
                Haptics.tap(); coach.shootWhenMatched.toggle()
            }
            toggle("Hope", icon: coach.voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill", on: coach.voiceOn, id: "poseVoice",
                   hint: "Hope talks you into the pose and chimes when it's perfect") {
                Haptics.tap(); coach.voiceOn.toggle()
            }
        }
    }
}
