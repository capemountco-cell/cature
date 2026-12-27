import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CatureCore

/// Silver for Mac: a menu bar app whose one job is to keep the folder your iPhone's photographs
/// arrive in, so they can be removed from the iPhone. It shows you that folder; it doesn't edit.
@main
struct SilverMacApp: App {
    @StateObject private var service = ReceiverService()

    var body: some Scene {
        MenuBarExtra {
            MenuContent().environmentObject(service)
        } label: {
            Image(systemName: menuIcon)
                .accessibilityLabel("Silver")
        }
        .menuBarExtraStyle(.window)

        Window("Pair iPhone", id: "pair") {
            PairView().environmentObject(service)
        }
        .windowResizability(.contentSize)
    }

    private var menuIcon: String {
        if case .receiving = service.status { return "arrow.down.circle.fill" }
        return "photo.stack"
    }
}

struct MenuContent: View {
    @EnvironmentObject private var service: ReceiverService
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "photo.stack").font(.system(size: 18))
                Text("Silver").font(.headline)
                Spacer()
            }
            Text(statusText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                service.openFolder()
            } label: {
                Label("Open Silver Folder", systemImage: "folder")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("o")

            if !service.recent.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Just arrived").font(.caption).foregroundStyle(.secondary)
                    ForEach(service.recent, id: \.self) { url in
                        Button {
                            service.reveal(url)
                        } label: {
                            Label(url.lastPathComponent, systemImage: "magnifyingglass")
                                .lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .help("Show in Finder")
                    }
                }
            }

            Divider()
            Text(service.folder.path)
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.head)
            HStack {
                Button("Pair iPhone…") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "pair")
                }
                Button("Change Folder…") { service.chooseFolder() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    private var statusText: String {
        switch service.status {
        case .starting: return "Starting…"
        case .waiting:
            let files = service.totalFiles == 1 ? "1 file" : "\(service.totalFiles) files"
            return "Ready. Open Silver on your iPhone on this network and new photographs arrive here. \(files) in the folder."
        case .receiving(let device, let count):
            return count == 0 ? "Connected to \(device)…" : "Receiving from \(device): \(count) \(count == 1 ? "file" : "files") so far."
        case .failed(let m): return m
        }
    }
}

/// The pairing code: the iPhone's Camera app reads it and opens Silver, which then trusts this Mac.
struct PairView: View {
    @EnvironmentObject private var service: ReceiverService
    @State private var confirmReset = false

    var body: some View {
        VStack(spacing: 16) {
            Text("Pair your iPhone").font(.title2.weight(.semibold))
            Text("Point your iPhone's Camera app at this code and tap the link. Silver opens on the iPhone and pairs with this Mac.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 320)
                .fixedSize(horizontal: false, vertical: true)
            if let image = qr(service.pairing.url.absoluteString) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 240, height: 240)
                    .padding(12)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Pairing code for \(service.pairing.macName)")
            }
            Text("Anyone who scans this code can send photographs to this Mac's Silver folder. Show it only to your own iPhone.")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
                .fixedSize(horizontal: false, vertical: true)
            Button("Make a New Code…") { confirmReset = true }
                .confirmationDialog("Make a new pairing code?", isPresented: $confirmReset) {
                    Button("Make New Code", role: .destructive) { service.resetPairing() }
                } message: {
                    Text("iPhones paired with the old code stop sending until they scan the new one. Nothing in the folder changes.")
                }
        }
        .padding(28)
    }

    private func qr(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { return nil }
        let rep = NSCIImageRep(ciImage: out)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}
