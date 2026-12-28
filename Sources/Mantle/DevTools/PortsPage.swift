import SwiftUI
import AppKit
import MantleCore
import MantleSystem

/// Dev servers and databases listening on this Mac: open one in the browser, or stop it.
struct PortsPage: View {
    @ObservedObject private var ports = PortsModel.shared
    @Environment(\.theme) private var theme

    var body: some View {
        let list = ports.entries
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(list.count)").font(theme.font(1.5, weight: .semibold)).monospacedDigit()
                Text(list.count == 1 ? "port listening" : "ports listening").font(theme.font(0.85)).foregroundStyle(QuietText())
                Spacer()
                Button { ports.refresh() } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                        .rotationEffect(.degrees(ports.scanning ? 360 : 0))
                        .animation(ports.scanning ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default,
                                   value: ports.scanning)
                }
                .buttonStyle(PressStyle()).help("Refresh")
            }
            .padding(.horizontal, 6)

            VStack(spacing: 0) {
                if let error = ports.error {
                    Label(error, systemImage: "exclamationmark.triangle").font(theme.font(0.85)).foregroundStyle(.orange)
                        .frame(maxWidth: .infinity).padding(.vertical, 20)
                } else if list.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "powerplug").font(.system(size: 24)).foregroundStyle(QuietText())
                        Text(ports.scannedOnce ? "Nothing is listening" : "Looking…").font(theme.font(0.95, weight: .semibold))
                        if ports.scannedOnce {
                            Text("Start a dev server and it shows up here.").font(theme.font(0.8)).foregroundStyle(QuietText())
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
                }
                ForEach(list) { e in PortRow(entry: e, last: e.id == list.last?.id) }
            }
            .padding(.vertical, 4)
            .glassTile(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .animation(.snappy(duration: 0.25), value: list.map(\.id))

            Text("Your own processes only. Stop asks politely first and forces it after 3 seconds.")
                .font(theme.font(0.75)).foregroundStyle(QuietText())
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
        }
        .onAppear { ports.watch(true) }
        .onDisappear { ports.watch(false) }
    }
}

private struct PortRow: View {
    @ObservedObject private var ports = PortsModel.shared
    @Environment(\.theme) private var theme
    let entry: PortsModel.Entry
    let last: Bool
    @State private var hovering = false

    private var p: ListeningPort { entry.port }

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: ":\(p.port)").font(theme.font(1.0, weight: .semibold)).monospacedDigit()
                    Text(p.command).font(theme.font(0.88)).lineLimit(1)
                    if !p.isLocalOnly {
                        Text("Network").font(theme.font(0.68, weight: .semibold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.25)))
                            .help("Other devices on your network can reach this port")
                    }
                }
                Text(subtitle).font(theme.font(0.76)).foregroundStyle(QuietText()).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 6)
            if p.kind.servesWeb {
                roundButton("safari", "Open localhost:\(p.port) in your browser") { ports.open(entry) }
            }
            if entry.isSystem {
                Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(QuietText())
                    .frame(width: 26).help("Part of macOS: Mantle won't stop it")
            } else if ports.stopping.contains(entry.id) {
                ProgressView().controlSize(.small).frame(width: 26)
            } else {
                ArmedButton(symbol: "stop.fill", confirmTitle: "Stop", help: "Stop \(p.command) (pid \(p.pid))") { ports.stop(entry) }
            }
        }
        .padding(.horizontal, 12).frame(height: 50)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(hovering ? 0.06 : 0)).padding(.horizontal, 4))
        .overlay(alignment: .bottom) { if !last { Divider().padding(.leading, 46).opacity(0.5) } }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { if p.kind.servesWeb { ports.open(entry) } }
        .contextMenu {
            if p.kind.servesWeb { Button("Open in Browser") { ports.open(entry) } }
            Button("Copy URL") { ports.copyURL(entry) }
            if entry.folder != nil { Button("Show Folder in Finder") { ports.revealFolder(entry) } }
            if !entry.isSystem { Divider(); Button("Stop \(p.command)") { ports.stop(entry) } }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var subtitle: String {
        // "Python" under a process named Python says nothing new.
        let kind = p.kind == .other || p.kind.title.lowercased() == p.command.lowercased() ? nil : p.kind.title
        var parts = [kind]
        if let f = entry.folder { parts.append((f as NSString).abbreviatingWithTildeInPath) }
        else { parts.append("pid \(p.pid)") }
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private var icon: some View {
        if let img = AppIconCache.icon(for: p.pid) {
            Image(nsImage: img).resizable()
        } else {
            Image(systemName: p.kind.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.accentColor)
                .frame(width: 24, height: 24)
                .background(Circle().fill(theme.accentColor.opacity(0.15)))
        }
    }

    private func roundButton(_ symbol: String, _ help: String, tint: Color? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint ?? Color.primary)
                .frame(width: 26, height: 26)
                .background(Circle().fill((tint ?? Color.primary).opacity(0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .help(help)
    }
}
