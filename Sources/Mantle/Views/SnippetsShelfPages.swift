import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MantleCore
import MantleSystem

// MARK: Snippets

/// Click a snippet to copy it. Pencil to edit, "+" to add, or save what's on the clipboard.
struct SnippetsPage: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @State private var editing: UUID?
    @State private var draftTitle = ""
    @State private var draftText = ""
    @State private var adding = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                actionButton("plus", "New snippet") { startNew() }
                actionButton("doc.on.clipboard", "Save clipboard") { model.saveClipboardAsSnippet() }
            }
            if adding || editing != nil { editor }
            if model.snippets.items.isEmpty && !adding {
                VStack(spacing: 6) {
                    Image(systemName: "text.quote").font(.system(size: 26)).foregroundStyle(.secondary)
                    Text("No snippets yet").font(theme.font(1.0, weight: .semibold))
                    Text("Save text you paste often, then copy it with one click.")
                        .font(theme.font(0.82)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 24)
            } else {
                VStack(spacing: 6) {
                    ForEach(model.snippets.items) { s in row(s) }
                }
            }
        }
    }

    private func row(_ s: Snippet) -> some View {
        HStack(spacing: 10) {
            Button { model.copySnippet(s) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.label).font(theme.font(0.95, weight: .semibold)).lineLimit(1)
                    Text(s.text.replacingOccurrences(of: "\n", with: " "))
                        .font(theme.font(0.8)).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Copy")
            Button { startEdit(s) } label: { Image(systemName: "pencil") }.buttonStyle(.borderless).help("Edit")
            Button { model.mutateSnippets { $0.remove(s.id) } } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).help("Delete")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Title (optional)", text: $draftTitle).textFieldStyle(.roundedBorder)
            TextEditor(text: $draftText)
                .font(theme.font(0.9))
                .frame(height: 90)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
            HStack {
                Spacer()
                Button("Cancel") { adding = false; editing = nil }
                Button(editing == nil ? "Add" : "Save") { commit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private func actionButton(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(theme.font(0.85, weight: .medium))
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func startNew() { draftTitle = ""; draftText = ""; editing = nil; adding = true }
    private func startEdit(_ s: Snippet) { draftTitle = s.title; draftText = s.text; editing = s.id; adding = false }
    private func commit() {
        if let id = editing { model.mutateSnippets { $0.update(id, title: draftTitle, text: draftText) } }
        else { model.mutateSnippets { $0.add(title: draftTitle, text: draftText) } }
        adding = false; editing = nil
    }
}

// MARK: File shelf

/// Drop files here to keep them handy; drag them back out into any app. Click to open.
struct ShelfPage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var convert = ConvertModel.shared
    @Environment(\.theme) private var theme
    @State private var targeted = false

    private let columns = [GridItem(.adaptive(minimum: 84), spacing: 8)]

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                dropZone
                ConvertDropZone()
            }
            if !convert.pending.isEmpty { ConvertPanel() }
            ConvertJobsList()
            if !model.shelf.items.isEmpty {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(model.shelf.items) { item in fileCell(item) }
                }
                HStack {
                    Text(model.shelf.items.count == 1 ? "1 file" : "\(model.shelf.items.count) files")
                        .font(theme.font(0.8)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear shelf") { model.mutateShelf { $0.clear() } }.buttonStyle(.borderless)
                }
            }
        }
        // The whole page takes the drop, not only the dashed box: a file dragged onto the
        // notch opens this page under the pointer, wherever it lands.
        .frame(maxWidth: .infinity, minHeight: 220, alignment: .top)
        .contentShape(Rectangle())
        .modifier(ShelfDrop(targeted: $targeted))
    }

    private var dropZone: some View {
        VStack(spacing: 6) {
            Image(systemName: targeted ? "tray.and.arrow.down.fill" : "tray.and.arrow.down")
                .font(.system(size: 24)).foregroundStyle(targeted ? theme.accentColor : .secondary)
            Text(model.shelf.items.isEmpty ? "Drop to keep handy" : "Drop more files")
                .font(theme.font(0.9, weight: .medium))
            Text("Files stay where they are")
                .font(theme.font(0.72)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 18)
        .background(RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .foregroundStyle(targeted ? theme.accentColor : Color.primary.opacity(0.2)))
        .background(RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous)
            .fill(targeted ? theme.accentColor.opacity(0.1) : .clear))
        .scaleEffect(targeted ? 1.02 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: targeted)
    }

    private func fileCell(_ item: ShelfItem) -> some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                .resizable().frame(width: 40, height: 40)
            Text(item.name).font(theme.font(0.72)).lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(alignment: .topTrailing) {
            Button { model.mutateShelf { $0.remove(item.id) } } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless).padding(3).help("Remove from shelf")
        }
        .overlay(alignment: .topLeading) {
            if ConvertModel.canConvert(item.url) {
                Button { withAnimation(.snappy) { convert.begin([item.url]) } } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless).padding(3).help("Convert…")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .help("\(item.path)\nDrag out to use it, double-click to open")
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(item.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            let targets = FileConverter.options(for: item.url)
            if !targets.isEmpty {
                Menu("Convert to") {
                    ForEach(targets) { t in Button(t.title) { ConvertModel.shared.quick(item.url, to: t) } }
                    Divider()
                    Button("More Options…") { convert.begin([item.url]) }
                }
            }
            Button("Remove from Shelf") { model.mutateShelf { $0.remove(item.id) } }
        }
    }
}

/// Accepts dropped files (Finder, Mail attachments saved to disk, a browser's downloads...).
struct ShelfDrop: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @Binding var targeted: Bool

    func body(content: Content) -> some View {
        content.onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in model.addToShelf([url]) }
                }
            }
            return true
        }
    }
}
