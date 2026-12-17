import AppKit
import MantleCore

/// Text snippets (click to copy) and the file shelf (drop files in, drag them out later).
extension AppModel {
    func mutateSnippets(_ change: (inout SnippetList) -> Void) {
        change(&snippets)
        do { try snippetsStore.save(snippets) } catch { NSLog("Mantle: snippets save failed: \(error)") }
    }

    func copySnippet(_ s: Snippet) {
        pasteboard.write(text: s.text)
        HUDController.shared.show(HUDMessage(title: "Copied \u{201C}\(s.label)\u{201D}", detail: "Paste it anywhere", symbol: "text.quote", page: .snippets))
    }

    /// Saves what's on the clipboard now as a new snippet.
    func saveClipboardAsSnippet() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            return showToast("Nothing to save", detail: "Copy some text first", warning: true, page: .snippets)
        }
        var added: Snippet?
        mutateSnippets { added = $0.add(text: text) }
        if added == nil { showToast("Already saved", detail: "That text is already a snippet", page: .snippets) }
    }

    func mutateShelf(_ change: (inout FileShelf) -> Void) {
        change(&shelf)
        do { try shelfStore.save(shelf) } catch { NSLog("Mantle: shelf save failed: \(error)") }
    }

    func addToShelf(_ urls: [URL]) {
        var n = 0
        mutateShelf { n = $0.add(urls) }
        if n > 0 {
            HUDController.shared.show(HUDMessage(title: n == 1 ? "1 file on the shelf" : "\(n) files on the shelf",
                                                 detail: "Drag them out whenever you need them", symbol: "tray.and.arrow.down", page: .shelf))
        }
    }
}
