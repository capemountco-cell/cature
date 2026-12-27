import SwiftUI
import CatureCore

/// Pairing with Silver for Mac, what has reached its folder, and freeing up this iPhone.
struct MacFolderView: View {
    @ObservedObject var link: MacLink
    @State private var safeCount = 0
    @State private var safeBytes: Int64 = 0
    @State private var waiting = 0
    @State private var confirmFree = false
    @State private var freeing = false
    @State private var message: String?
    @State private var confirmUnpair = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let pairing = link.pairing {
                    paired(pairing)
                } else {
                    unpaired
                }
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Mac folder")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh(); link.syncSoon(after: 0.2) }
        .onChange(of: link.confirmed) { _, _ in refresh() }
        .onChange(of: link.status) { _, _ in refresh() }
    }

    // MARK: Not paired

    private var unpaired: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keep your photographs on your Mac and free up this iPhone.")
                .font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
            Text("Silver for Mac keeps a folder of your photographs: every original exactly as captured, and a developed full-resolution TIFF with no compression. They go straight from this iPhone to your Mac over your own Wi-Fi, encrypted, never through a server.")
                .font(Theme.body(14)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    step(1, "Open Silver for Mac. It sits in the menu bar.")
                    step(2, "Choose Pair iPhone. It shows a code.")
                    step(3, "Point this iPhone's Camera app at the code and tap the link. Silver opens and pairs.")
                }
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(Theme.body(15, weight: .bold)).foregroundStyle(Theme.champagne).frame(width: 18)
            Text(text).font(Theme.body(15)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Paired

    @ViewBuilder private func paired(_ pairing: MacSync.Pairing) -> some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "desktopcomputer").font(.system(size: 20)).foregroundStyle(Theme.champagne)
                    Text(pairing.macName).font(Theme.body(17, weight: .semibold)).foregroundStyle(Theme.text)
                }
                Text(statusText).font(Theme.body(14)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("macFolderStatus")
                if case .sending(let done, let total) = link.status, total > 0 {
                    ProgressView(value: Double(done), total: Double(total)).tint(Theme.champagne)
                }
            }
            .accessibilityElement(children: .combine)
        }

        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text(safeCount == 0 ? "Nothing to free up yet" : "\(safeCount) \(safeCount == 1 ? "photograph is" : "photographs are") safely on your Mac")
                    .font(Theme.body(16, weight: .semibold)).foregroundStyle(Theme.text)
                Text(freeNote).font(Theme.body(13)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                Button {
                    confirmFree = true
                } label: {
                    HStack {
                        if freeing { ProgressView().tint(.black) }
                        Text(freeing ? "Checking with your Mac…" : "Free up \(ByteCountFormatter.string(fromByteCount: safeBytes, countStyle: .file))")
                    }
                    .font(Theme.body(16, weight: .semibold))
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Capsule().fill(Color.white))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(safeCount == 0 || freeing)
                .opacity(safeCount == 0 ? 0.4 : 1)
                .accessibilityIdentifier("macFreeUp")
                if let message {
                    Text(message).font(Theme.body(13)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .confirmationDialog(confirmTitle, isPresented: $confirmFree, titleVisibility: .visible) {
            Button("Remove from this iPhone", role: .destructive) { free() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Silver checks with your Mac first. Only photographs whose every file is in its Silver folder are removed. They stay on your Mac.")
        }

        Card(padding: 6) {
            VStack(spacing: 0) {
                Toggle(isOn: $link.sendDeveloped) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Send developed TIFF").font(Theme.body(15)).foregroundStyle(Theme.text)
                        Text(link.sendDeveloped
                             ? "Each photograph's look, developed at full resolution as a 16-bit TIFF with no compression, next to its originals."
                             : "Originals only. The look you gave a photograph isn't kept once it's removed from this iPhone.")
                            .font(Theme.body(12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Theme.amber)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .frame(minHeight: Theme.minTouch)

                Button { link.syncSoon(after: 0) } label: {
                    row("Send now", icon: "arrow.up.circle")
                }.buttonStyle(.plain)
                Button(role: .destructive) { confirmUnpair = true } label: {
                    row("Unpair this Mac", icon: "xmark.circle", tint: Theme.danger)
                }.buttonStyle(.plain)
            }
        }
        .confirmationDialog("Unpair \(pairing.macName)?", isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button("Unpair", role: .destructive) { link.unpair() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nothing is deleted on either device. To pair again, scan the Mac's code.")
        }

        Text("Photographs go across while Silver is open and this iPhone and your Mac are on the same network. Frames still developing on a film roll wait until they're ready.")
            .font(Theme.body(12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    private func row(_ title: String, icon: String, tint: Color = Theme.text) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 16)).foregroundStyle(tint).frame(width: 22)
            Text(title).font(Theme.body(15)).foregroundStyle(tint)
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(minHeight: Theme.minTouch)
        .contentShape(Rectangle())
    }

    private var statusText: String {
        switch link.status {
        case .unpaired: return "Not paired."
        case .idle: return waiting == 0 ? "Everything is on your Mac." : "\(waiting) waiting to go to your Mac."
        case .searching: return "Looking for your Mac on this network…"
        case .sending(let done, let total): return "Sending \(min(done + 1, total)) of \(total)…"
        case .upToDate:
            if let d = link.lastSynced {
                return "Up to date. Last sent \(d.formatted(date: .abbreviated, time: .shortened))."
            }
            return "Up to date."
        case .notFound: return "Your Mac isn't on this network, or Silver for Mac isn't open. \(waiting) waiting."
        case .failed(let m): return m
        }
    }

    private var freeNote: String {
        safeCount == 0
            ? "Once photographs have reached your Mac, you can remove them from this iPhone here."
            : "Removing them frees about \(ByteCountFormatter.string(fromByteCount: safeBytes, countStyle: .file)) on this iPhone. Each one stays in your Mac's Silver folder."
    }

    private var confirmTitle: String {
        safeCount == 1 ? "Remove 1 photograph from this iPhone?" : "Remove \(safeCount) photographs from this iPhone?"
    }

    private func refresh() {
        let safe = link.photosSafeOnMac()
        safeCount = safe.count
        safeBytes = link.bytesOnPhone(safe)
        waiting = link.photosWaiting()
    }

    private func free() {
        let photos = link.photosSafeOnMac()
        freeing = true
        message = nil
        Task {
            let result = await link.freeUpSpace(photos)
            freeing = false
            switch result {
            case .removed(let n):
                message = n == 0 ? "Nothing was removed: your Mac's folder no longer has those files."
                    : (n == 1 ? "Removed 1 photograph. It's in your Mac's Silver folder." : "Removed \(n) photographs. They're in your Mac's Silver folder.")
            case .macUnreachable:
                message = "Your Mac couldn't be reached just now, so nothing was removed. Open Silver for Mac and try again."
            }
            refresh()
        }
    }
}
