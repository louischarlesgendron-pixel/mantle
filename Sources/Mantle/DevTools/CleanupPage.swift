import SwiftUI
import AppKit
import MantleCore
import MantleSystem

/// How much space developer caches and old node_modules take, and clearing them after a confirm.
struct CleanupPage: View {
    @ObservedObject private var cleanup = CleanupModel.shared
    @Environment(\.theme) private var theme
    @State private var confirm: CleanupTarget?
    @State private var confirmNodeModules = false

    var body: some View {
        VStack(spacing: 12) {
            summary
            if cleanup.anyDenied { accessBanner }
            cachesCard
            nodeModulesCard
            Text("Everything here is rebuilt or downloaded again when a tool needs it. Your code and settings aren't touched.")
                .font(theme.font(0.75)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
        }
        .onAppear { cleanup.scan() }
        .confirmationDialog(confirm.map { "Clear \($0.title)?" } ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            presenting: confirm) { t in
            Button("Clear \(sizeText(t))", role: .destructive) { cleanup.clear(t) }
        } message: { t in
            Text(t.detail + (t.method == .deleteContents ? " The files are deleted, not moved to the Trash." : ""))
        }
        .confirmationDialog("Delete \(selectedCount) node_modules folders?", isPresented: $confirmNodeModules) {
            Button("Delete \(Format.bytes(cleanup.totalSelectedNodeModules))", role: .destructive) { cleanup.deleteSelectedNodeModules() }
        } message: {
            Text("They're deleted, not moved to the Trash. Run npm install (or yarn, pnpm) in a project to get its packages back.")
        }
    }

    private var selectedCount: Int { cleanup.selectedNodeModules.count }

    private var summary: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Format.bytes(cleanup.totalCaches + cleanup.nodeModules.reduce(0) { $0 + $1.bytes }))
                .font(theme.font(1.5, weight: .semibold)).monospacedDigit()
                .contentTransition(.numericText())
            Text(cleanup.measuring ? "found so far…" : "could be freed").font(theme.font(0.85)).foregroundStyle(.secondary)
            Spacer()
            if cleanup.freed > 0 {
                Text("\(Format.bytes(cleanup.freed)) freed").font(theme.font(0.8, weight: .semibold)).foregroundStyle(.green)
            }
            Button { cleanup.scan(force: true) } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(PressStyle()).disabled(cleanup.measuring).help("Measure again")
        }
        .padding(.horizontal, 6)
        .animation(.snappy, value: cleanup.totalCaches)
    }

    private var accessBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.shield").font(.system(size: 18)).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Some folders are off-limits").font(theme.font(0.88, weight: .semibold))
                Text("Allow Mantle in Full Disk Access to measure them.").font(theme.font(0.76)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Settings") { cleanup.openFullDiskAccess() }.controlSize(.small)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous).fill(Color.orange.opacity(0.12)))
    }

    // MARK: Caches

    private var cachesCard: some View {
        let rows = cleanup.present.sorted { (cleanup.states[$0.id]?.bytes ?? -1) > (cleanup.states[$1.id]?.bytes ?? -1) }
        return VStack(spacing: 0) {
            if rows.isEmpty {
                Text(cleanup.lastScan == nil ? "Looking for caches…" : "No developer caches on this Mac.")
                    .font(theme.font(0.9)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 22)
            }
            ForEach(rows) { t in cacheRow(t, last: t.id == rows.last?.id) }
        }
        .padding(.vertical, 4)
        .glassTile(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .animation(.snappy(duration: 0.25), value: rows.map(\.id))
    }

    private func cacheRow(_ t: CleanupTarget, last: Bool) -> some View {
        let state = cleanup.states[t.id] ?? .measuring
        return HStack(spacing: 10) {
            Image(systemName: t.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.accentColor)
                .frame(width: 26, height: 26).background(Circle().fill(theme.accentColor.opacity(0.15)))
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).font(theme.font(0.9, weight: .medium)).lineLimit(1)
                Text(note(state, t)).font(theme.font(0.74)).foregroundStyle(.secondary).lineLimit(2)
            }
            .help(t.detail)
            Spacer(minLength: 6)
            trailing(state, t)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .overlay(alignment: .bottom) { if !last { Divider().padding(.leading, 48).opacity(0.5) } }
        .contextMenu {
            ForEach(t.resolvedPaths(home: NSHomeDirectory()).filter { FileManager.default.fileExists(atPath: $0) }, id: \.self) { p in
                Button("Show \((p as NSString).lastPathComponent) in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
                }
            }
        }
    }

    private func note(_ s: CleanupModel.RowState, _ t: CleanupTarget) -> String {
        switch s {
        case .denied: return "Needs Full Disk Access to measure"
        case .unavailable(let why), .failed(let why): return why
        default: return t.detail
        }
    }

    @ViewBuilder
    private func trailing(_ s: CleanupModel.RowState, _ t: CleanupTarget) -> some View {
        switch s {
        case .measuring, .clearing:
            ProgressView().controlSize(.small)
        case .size(let b):
            HStack(spacing: 8) {
                Text(Format.bytes(b)).font(theme.font(0.85, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(b > 0 ? Color.primary : Color.secondary)
                clearButton(disabled: b == 0) { confirm = t }
            }
        case .denied:
            Button("Allow") { cleanup.openFullDiskAccess() }.controlSize(.small)
        case .unavailable, .failed:
            Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
        }
    }

    private func clearButton(disabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("Clear").font(theme.font(0.78, weight: .semibold))
                .padding(.horizontal, 10).frame(height: 24)
                .background(Capsule().fill(Color.primary.opacity(disabled ? 0.04 : 0.12)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }

    private func sizeText(_ t: CleanupTarget) -> String {
        if t.id == .docker { return cleanup.states[t.id]?.bytes.map { "up to \(Format.bytes($0))" } ?? "" }
        return cleanup.states[t.id]?.bytes.map(Format.bytes) ?? ""
    }

    // MARK: node_modules

    private var nodeModulesCard: some View {
        let list = cleanup.nodeModules
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "shippingbox").foregroundStyle(theme.accentColor)
                Text("Project node_modules").font(theme.font(0.92, weight: .semibold))
                Spacer()
                if cleanup.scanningProjects { ProgressView().controlSize(.small) }
                Menu {
                    ForEach(cleanup.projectFolders, id: \.self) { f in
                        Button("Stop searching \((f as NSString).abbreviatingWithTildeInPath)") { cleanup.removeProjectFolder(f) }
                    }
                    if !cleanup.projectFolders.isEmpty { Divider() }
                    Button("Add a Folder…") { cleanup.addProjectFolder() }
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Choose which folders to search for projects")
            }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)

            if cleanup.projectFolders.isEmpty {
                emptyNote("Add the folder your projects live in to find their node_modules.")
            } else if list.isEmpty && !cleanup.scanningProjects {
                emptyNote("No node_modules in \(cleanup.projectFolders.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")).")
            }
            ForEach(list.prefix(30)) { nm in nodeRow(nm, last: nm.id == list.prefix(30).last?.id) }

            if !list.isEmpty {
                HStack {
                    Text("Projects untouched for 30 days are selected.").font(theme.font(0.74)).foregroundStyle(.secondary)
                    Spacer()
                    if cleanup.deletingNodeModules { ProgressView().controlSize(.small) }
                    Button("Delete \(selectedCount)") { confirmNodeModules = true }
                        .controlSize(.small)
                        .disabled(selectedCount == 0 || cleanup.deletingNodeModules)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
        }
        .glassTile(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func emptyNote(_ s: String) -> some View {
        Text(s).font(theme.font(0.8)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.bottom, 12)
    }

    private func nodeRow(_ nm: DevCleaner.NodeModules, last: Bool) -> some View {
        let on = cleanup.selectedNodeModules.contains(nm.path)
        return Button {
            if on { cleanup.selectedNodeModules.remove(nm.path) } else { cleanup.selectedNodeModules.insert(nm.path) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16)).foregroundStyle(on ? theme.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(nm.projectName).font(theme.font(0.88, weight: .medium)).lineLimit(1)
                    Text("Last changed \(nm.lastUsed.formatted(.relative(presentation: .named)))")
                        .font(theme.font(0.72)).foregroundStyle(.secondary)
                }
                Spacer()
                Text(Format.bytes(nm.bytes)).font(theme.font(0.82, weight: .semibold)).monospacedDigit()
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help((nm.projectPath as NSString).abbreviatingWithTildeInPath)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: nm.path)]) }
        }
    }
}
