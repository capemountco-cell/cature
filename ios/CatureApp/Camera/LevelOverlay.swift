import SwiftUI
import CoreMotion

/// Horizon level from the accelerometer. The line turns amber when the camera is level.
struct LevelOverlay: View {
    @StateObject private var motion = LevelMotion()

    var body: some View {
        let level = abs(motion.rollDegrees) < 1
        ZStack {
            Rectangle().fill(Color.white.opacity(0.35)).frame(width: 40, height: 1).offset(x: -90)
            Rectangle().fill(Color.white.opacity(0.35)).frame(width: 40, height: 1).offset(x: 90)
            Rectangle().fill(level ? Theme.amber : Color.white.opacity(0.8)).frame(width: 120, height: 1.5)
                .rotationEffect(.degrees(-motion.rollDegrees))
        }
        .onAppear { motion.start() }
        .onDisappear { motion.stop() }
        .accessibilityLabel("Level")
        .accessibilityValue(level ? "Level" : "\(Int(motion.rollDegrees.rounded())) degrees")
    }
}

final class LevelMotion: ObservableObject {
    @Published var rollDegrees: Double = 0
    private let manager = CMMotionManager()

    func start() {
        guard manager.isAccelerometerAvailable, !manager.isAccelerometerActive else { return }
        manager.accelerometerUpdateInterval = 1.0 / 20
        manager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let a = data?.acceleration else { return }
            // Angle of gravity in the screen plane; 0 when the phone is upright in portrait.
            var deg = atan2(a.x, -a.y) * 180 / .pi
            // Snap to the nearest quarter turn so the level also works in landscape.
            deg -= (deg / 90).rounded() * 90
            self?.rollDegrees = deg
        }
    }

    func stop() { manager.stopAccelerometerUpdates() }
}
