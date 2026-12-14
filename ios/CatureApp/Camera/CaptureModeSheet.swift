import SwiftUI
import CatureCore

/// Capture mode picker. Says plainly what each mode records and what this camera can really do.
struct CaptureModeSheet: View {
    @EnvironmentObject private var camera: CameraModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Capture mode").font(Theme.title(22)).foregroundStyle(Theme.text).padding(.top, 20)
                ForEach(CaptureMode.allCases, id: \.self) { mode in
                    let plan = camera.engine.plan(for: mode, lowLight: camera.lowLight)
                    Button {
                        Haptics.tick()
                        settings.captureMode = mode
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(mode.title).font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
                                Spacer()
                                Badge(text: plan.format.badge, color: plan.format.isRAW ? Theme.amber : Theme.champagne)
                                if settings.captureMode == mode { Image(systemName: "checkmark").foregroundStyle(Theme.amber) }
                            }
                            Text(mode.explanation).font(Theme.body(13)).foregroundStyle(Theme.secondary)
                                .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                            if let reason = plan.fallbackReason {
                                Label(reason, systemImage: "info.circle").font(Theme.body(12)).foregroundStyle(Theme.amber)
                                    .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: Theme.corner).fill(Theme.raised))
                        .overlay(RoundedRectangle(cornerRadius: Theme.corner).stroke(settings.captureMode == mode ? Theme.champagne : .clear, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(settings.captureMode == mode ? .isSelected : [])
                }
                Text("Now recording: \(camera.plan.format.provenance)")
                    .font(Theme.body(12)).foregroundStyle(Theme.secondary).padding(.top, 6)
            }
            .padding(.horizontal, 18).padding(.bottom, 24)
        }
    }
}
