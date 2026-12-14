import SwiftUI

/// Three short pages shown once. The camera permission prompt follows when the camera starts.
struct OnboardingScreen: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var page = 0

    private let pages: [(icon: String, title: String, body: String)] = [
        ("camera.aperture", "Cature", "A camera that records what the sensor saw, then develops it like film - with tone and colour you choose, not ones chosen for you."),
        ("square.stack.3d.down.right", "RAW first, and honest about it",
         "Cature captures sensor RAW when your iPhone allows it and always tells you what was really recorded: RAW, a fused RAW bracket, ProRAW or a processed HEIC."),
        ("lock.shield", "Yours, on your phone",
         "Photographs stay on this device. No account is needed. Sharing happens only in albums you join and only while you switch a sharing session on."),
    ]

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                TabView(selection: $page) {
                    ForEach(0..<pages.count, id: \.self) { i in
                        VStack(spacing: 18) {
                            Spacer()
                            Image(systemName: pages[i].icon).font(.system(size: 64, weight: .ultraLight)).foregroundStyle(Theme.champagne)
                                .accessibilityHidden(true)
                            Text(pages[i].title).font(Theme.title(28)).foregroundStyle(Theme.text).multilineTextAlignment(.center)
                            Text(pages[i].body).font(Theme.body(16)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(); Spacer()
                        }
                        .padding(.horizontal, 32)
                        .tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                Button(page < pages.count - 1 ? "Continue" : "Open the camera") {
                    if page < pages.count - 1 { withAnimation { page += 1 } } else { settings.hasOnboarded = true }
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("onboardingContinue")
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
        .preferredColorScheme(.dark)
    }
}
