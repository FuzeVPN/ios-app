import Foundation
import UIKit

/// Only a user-prepared v1 report can be exported. The system picker copies
/// the protected file to the destination selected by the user.
@MainActor
final class DiagnosticExporter: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    private var pending: (picker: UIDocumentPickerViewController, reply: BridgeReply, url: URL)?

    func present(_ call: BridgeCall, scene: UIWindowScene?, reply: BridgeReply) throws {
        guard pending == nil else { throw BridgeError("diagnostic_export_in_progress") }
        guard let host = scene?.keyWindow?.rootViewController, host.presentedViewController == nil,
              host.viewIfLoaded?.window != nil else { throw BridgeError("diagnostic_export_failed") }
        guard let json = try? call.string("json") else { throw BridgeError("diagnostic_export_invalid") }
        let data = try DiagnosticPayload.encode(json)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fuzevpn-diagnostic.json")
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch { throw BridgeError("diagnostic_export_failed") }
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = self
        picker.presentationController?.delegate = self
        pending = (picker, reply, url)
        host.present(picker, animated: true)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish(controller, saved: false)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finish(controller, saved: !urls.isEmpty)
    }

    /// Swiping the sheet down may call neither method of the picker's
    /// delegate: without an answer, every later export would be refused.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard let picker = presentationController.presentedViewController as? UIDocumentPickerViewController
        else { return }
        finish(picker, saved: false)
    }

    private func finish(_ controller: UIDocumentPickerViewController, saved: Bool) {
        guard let request = pending, request.picker === controller else { return }
        pending = nil
        try? FileManager.default.removeItem(at: request.url)
        request.reply.success(saved)
    }
}
