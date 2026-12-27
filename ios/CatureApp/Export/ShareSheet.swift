import SwiftUI
import UIKit

/// The system share sheet.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    var onComplete: (() -> Void)? = nil

    init(items: [Any], onComplete: (() -> Void)? = nil) {
        self.items = items
        self.onComplete = onComplete
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        let done = onComplete
        controller.completionWithItemsHandler = { _, _, _, _ in done?() }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Identifiable wrapper so a set of files can drive `.sheet(item:)`.
struct ShareItems: Identifiable {
    let id = UUID()
    let urls: [URL]
}

import MessageUI

/// A new message in Messages with the files already attached, ready to pick who it goes to.
struct MessageComposer: UIViewControllerRepresentable {
    let urls: [URL]
    var onDone: () -> Void

    /// False on devices that can't send iMessage or MMS with attachments (an iPad without Messages,
    /// the simulator); the caller offers the share sheet instead.
    static var available: Bool { MFMessageComposeViewController.canSendText() && MFMessageComposeViewController.canSendAttachments() }

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let controller = MFMessageComposeViewController()
        controller.messageComposeDelegate = context.coordinator
        for url in urls {
            controller.addAttachmentURL(url, withAlternateFilename: url.lastPathComponent)
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: MFMessageComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let onDone: () -> Void
        init(onDone: @escaping () -> Void) { self.onDone = onDone }
        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            controller.dismiss(animated: true)
            onDone()
        }
    }
}
