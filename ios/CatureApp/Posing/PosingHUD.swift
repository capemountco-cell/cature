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

/// What the posing guide puts on the camera: the step, what to move, how close you are, and
/// Shoot when matched. Nothing shows when no pose is chosen.
struct PosingHUD: View {
    @ObservedObject var coach: PoseCoach
    var topInset: CGFloat
    var bottomInset: CGFloat
    var onChoose: () -> Void

    var body: some View {
        if let pose = coach.pose {
            ZStack {
                VStack(spacing: 8) {
                    topBar
                    if let hint = coach.hint {
                        Text(hint)
                            .font(Theme.body(13, weight: .semibold))
                            .foregroundStyle(Color(hex: 0x1A1209))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Capsule().fill(Theme.amber.opacity(0.94)))
                            .accessibilityIdentifier("poseHint")
                            .transition(.opacity)
                    }
                    Spacer()
                    HStack(alignment: .bottom) {
                        bottomLeft(pose)
                        Spacer()
                        ring
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, topInset)
                .padding(.bottom, bottomInset)
            }
            .environment(\.colorScheme, .dark)
            .animation(.easeOut(duration: 0.2), value: coach.hint)
            .transition(.opacity)
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { Haptics.tap(); withAnimation { coach.stop() } } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Color.black.opacity(0.62)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close pose guide")
            .accessibilityIdentifier("poseClose")

            Button { Haptics.tap(); coach.voiceOn.toggle() } label: {
                Image(systemName: coach.voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(coach.voiceOn ? Theme.champagne : Theme.text)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Color.black.opacity(0.62)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hope's voice")
            .accessibilityValue(coach.voiceOn ? "On" : "Off")
            .accessibilityHint("Hope talks you into the pose and chimes when it's perfect")
            .accessibilityIdentifier("poseVoice")

            if let step = coach.currentStep, let pose = coach.pose {
                Button { Haptics.tick(); coach.nextStep() } label: {
                    HStack(spacing: 10) {
                        Text("\(coach.step + 1)")
                            .font(Theme.body(13, weight: .bold)).foregroundStyle(.black)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Theme.text))
                        Text(step).font(Theme.body(15, weight: .medium)).foregroundStyle(Theme.text)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if pose.steps.count > 1 {
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .frame(minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.black.opacity(0.62)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Step \(coach.step + 1) of \(pose.steps.count): \(step)")
                .accessibilityHint(pose.steps.count > 1 ? "Shows the next step" : "")
                .accessibilityIdentifier("poseStep")
            }
        }
    }

    private func bottomLeft(_ pose: Pose) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { Haptics.tap(); onChoose() } label: {
                Text(pose.name).font(Theme.body(14, weight: .medium)).foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .background(Capsule().fill(Color.black.opacity(0.62)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pose: \(pose.name)")
            .accessibilityHint("Choose another pose")
            .accessibilityIdentifier("poseName")

            Button { Haptics.tap(); coach.shootWhenMatched.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: coach.shootWhenMatched ? "checkmark" : "camera.shutter.button")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Shoot when matched").font(Theme.body(14, weight: .semibold))
                }
                .foregroundStyle(coach.shootWhenMatched ? Color.black : Theme.champagne)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(Capsule().fill(coach.shootWhenMatched ? Theme.champagne : Color.black.opacity(0.62)))
                .overlay(Capsule().stroke(Theme.champagne, lineWidth: coach.shootWhenMatched ? 0 : 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shoot when matched")
            .accessibilityValue(coach.shootWhenMatched ? "On" : "Off")
            .accessibilityHint("Takes the photograph by itself once the pose is held for a moment")
            .accessibilityIdentifier("poseAutoShoot")
        }
    }

    @ViewBuilder private var ring: some View {
        let score = coach.score
        let matched = (score ?? 0) >= PoseCoach.matchedAt
        ZStack {
            Circle().fill(Color.black.opacity(0.62))
            Circle().stroke(Color.white.opacity(0.2), lineWidth: 5).padding(5)
            Circle().trim(from: 0, to: CGFloat(score ?? 0))
                .stroke(matched ? Theme.champagne : Color.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90)).padding(5)
            if coach.holdProgress > 0 {
                Circle().trim(from: 0, to: CGFloat(coach.holdProgress))
                    .stroke(Theme.champagne, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(12)
            }
            if let score {
                Text("\(Int((score * 100).rounded()))").font(Theme.body(15, weight: .bold)).foregroundStyle(Theme.text)
                    .monospacedDigit()
            } else {
                Image(systemName: "figure.stand").font(.system(size: 18)).foregroundStyle(Theme.secondary)
            }
        }
        .frame(width: 64, height: 64)
        .animation(.easeOut(duration: 0.15), value: score)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.map { "Match \(Int(($0 * 100).rounded())) percent" + ($0 >= PoseCoach.matchedAt ? ", matched" : "") } ?? "Not reading a pose yet")
        .accessibilityIdentifier("poseMatch")
    }
}
