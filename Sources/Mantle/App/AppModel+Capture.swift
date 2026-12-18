import AppKit
import MantleCore
import MantleSystem

/// Screenshot, copy text and scan QR: you drag over any part of the screen (Esc cancels),
/// using macOS's own selection tool. The first time, macOS asks for Screen Recording.
extension AppModel {
    enum CaptureKind { case screenshot, text, qr }

    func capture(_ kind: CaptureKind) {
        NotchController.shared.close()
        // Without Screen Recording, macOS hands back only the wallpaper: ask first instead
        // of failing with "no text found".
        // (askPermission also handles the case where Settings shows Mantle on but macOS
        // still refuses it: an older copy's switch, or a grant that needs a relaunch.)
        if !CGPreflightScreenCaptureAccess() {
            let name = kind == .text ? "Copy text" : kind == .qr ? "Scan QR" : "Screenshot"
            return askPermission(.screenRecording, for: name)
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mantle-capture-\(UUID().uuidString).png")
        Task.detached(priority: .userInitiated) {
            // Let the panel get out of the way first.
            try? await Task.sleep(for: .milliseconds(250))
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-i", "-x", file.path]
            do { try p.run() } catch { return }
            p.waitUntilExit()
            defer { try? FileManager.default.removeItem(at: file) }
            await self.processCapture(kind, file: file)
        }
    }

    /// Everything after the selection (also used by checks, with a prepared image).
    nonisolated func processCapture(_ kind: CaptureKind, file: URL) async {
        do {
            guard let image = ImageReading.load(file) else { return } // cancelled
            let result: (String, String?)
            switch kind {
            case .screenshot: result = ("", nil)
            case .text: result = ("text", ImageReading.text(in: image))
            case .qr: result = ("qr", ImageReading.codes(in: image).first)
            }
            let png = kind == .screenshot ? try? Data(contentsOf: file) : nil
            await MainActor.run { self.finishCapture(kind, text: result.1, png: png) }
        }
    }

    private func finishCapture(_ kind: CaptureKind, text: String?, png: Data?) {
        switch kind {
        case .screenshot:
            guard let png else { return }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setData(png, forType: .png)
            HUDController.shared.show(HUDMessage(title: "Screenshot copied", detail: "Paste it anywhere", symbol: "camera.viewfinder", page: .clipboard))
        case .text:
            guard let text, !text.isEmpty else {
                return showToast("No text found there", detail: "Try selecting a larger area", warning: true, page: .clipboard)
            }
            pasteboard.write(text: text)
            let preview = text.replacingOccurrences(of: "\n", with: " ")
            HUDController.shared.show(HUDMessage(title: "Text copied to your clipboard",
                                                 detail: String(preview.prefix(44)) + (preview.count > 44 ? "…" : ""),
                                                 symbol: "text.viewfinder",
                                                 action: { [weak self] in
                                                     self?.pasteboard.write(text: text)
                                                     HUDController.shared.show(HUDMessage(title: "Copied again", detail: String(preview.prefix(44)), symbol: "doc.on.doc", page: .clipboard))
                                                 },
                                                 actionHint: "Click to copy it again"))
        case .qr:
            guard let text else {
                return showToast("No QR code found there", detail: "Select the whole code", warning: true, page: .clipboard)
            }
            pasteboard.write(text: text)
            let isLink = URL(string: text).map { $0.scheme == "http" || $0.scheme == "https" } ?? false
            HUDController.shared.show(HUDMessage(title: isLink ? "Copied link from QR code" : "Copied QR code",
                                                 detail: String(text.prefix(48)), symbol: "qrcode.viewfinder",
                                                 action: isLink ? { if let u = URL(string: text) { NSWorkspace.shared.open(u) } } : nil,
                                                 actionHint: isLink ? "Click to open the link" : nil, page: .clipboard))
        }
    }
}
