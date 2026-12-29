import SwiftUI
import AppKit
import MantleCore
import MantleSystem

// MARK: - Colors

/// Pick a color from anywhere on screen; it's copied at once and kept here.
/// Click a swatch to copy it again, or copy the shown color in any format.
struct ColorsPage: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @State private var selected: UUID?

    private var history: [PickedColor] { model.settings.colorHistory.items }
    private var shown: PickedColor? { history.first { $0.id == selected } ?? history.first }

    var body: some View {
        VStack(spacing: 12) {
            hero
            if let c = shown { formats(c) }
            if !history.isEmpty { recents }
        }
    }

    private var hero: some View {
        HStack(spacing: 14) {
            ZStack {
                if let c = shown {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(c.color.color)
                } else {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                        .opacity(0.8)
                }
                RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
            }
            .frame(width: 76, height: 76)
            .animation(.smooth(duration: 0.25), value: shown?.id)

            VStack(alignment: .leading, spacing: 8) {
                if let c = shown {
                    Text(c.string(model.settings.colorFormat))
                        .font(.system(size: 15, weight: .semibold, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7)
                        .textSelection(.enabled)
                    Text(c.date, style: .relative).font(theme.font(0.78)).foregroundStyle(QuietText())
                        + Text(" ago").font(theme.font(0.78)).foregroundStyle(QuietText())
                } else {
                    Text("Pick any color on screen").font(theme.font(1.0, weight: .semibold))
                    Text("It's copied right away and saved here.").font(theme.font(0.82)).foregroundStyle(QuietText())
                }
                Button { model.pickColor() } label: {
                    Label("Pick a Color", systemImage: "eyedropper").font(theme.font(0.9, weight: .semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Capsule().fill(theme.accentColor))
                        .foregroundStyle(theme.textOnAccent)
                }
                .buttonStyle(PressStyle())
                .keyboardShortcut("p", modifiers: .command)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .glassTile(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func formats(_ c: PickedColor) -> some View {
        VStack(spacing: 0) {
            ForEach(ColorFormat.allCases) { f in
                let isDefault = f == model.settings.colorFormat
                HStack(spacing: 10) {
                    Text(f.title).font(theme.font(0.8, weight: .semibold)).foregroundStyle(QuietText())
                        .frame(width: 56, alignment: .leading)
                    Text(c.string(f)).font(.system(size: 12, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 6)
                    Button { model.settings.colorFormat = f } label: {
                        Image(systemName: isDefault ? "star.fill" : "star")
                            .foregroundStyle(isDefault ? theme.accentColor : .secondary)
                    }
                    .buttonStyle(PressStyle())
                    .help(isDefault ? "Copied by default" : "Copy this format by default")
                    Button { model.copyColor(c, as: f) } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(PressStyle()).help("Copy \(f.title)")
                }
                .padding(.horizontal, 14).frame(height: 36)
                if f != ColorFormat.allCases.last { Divider().padding(.leading, 80).opacity(0.5) }
            }
        }
        .padding(.vertical, 4)
        .glassTile(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var recents: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recent").font(theme.font(0.95, weight: .semibold))
                Spacer()
                Button("Clear") { selected = nil; model.clearColors() }
                    .buttonStyle(.plain).font(theme.font(0.82)).foregroundStyle(QuietText())
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 8), spacing: 8) {
                ForEach(history) { c in
                    Button {
                        selected = c.id
                        model.copyColor(c)
                    } label: {
                        Circle().fill(c.color.color)
                            .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
                            .overlay(Circle().stroke(theme.accentColor, lineWidth: 2.5).padding(-3.5)
                                .opacity(c.id == shown?.id ? 1 : 0))
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(PressStyle())
                    .help(c.string(model.settings.colorFormat))
                    .contextMenu {
                        ForEach(ColorFormat.allCases) { f in Button("Copy \(f.title)") { model.copyColor(c, as: f) } }
                        Divider()
                        Button("Remove", role: .destructive) { model.removeColor(c.id) }
                    }
                }
            }
        }
        .padding(14)
        .glassTile(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

// MARK: - Activity

/// Which apps are using the CPU, memory, GPU or battery right now, with a way to quit them.
struct ActivityPage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var live = AppModel.shared.live
    @Environment(\.theme) private var theme

    var body: some View {
        let ranking = model.activityRanking
        let rows = ranking.top(model.processes)
        let maxValue = rows.map(ranking.value).max() ?? 1
        VStack(spacing: 12) {
            rankingPicker

            summary(ranking)

            VStack(spacing: 0) {
                if rows.isEmpty {
                    Text(emptyText(ranking))
                        .font(theme.font(0.9)).foregroundStyle(QuietText())
                        .frame(maxWidth: .infinity).padding(.vertical, 24)
                }
                ForEach(rows) { p in
                    ProcessRow(process: p, ranking: ranking, fraction: maxValue > 0 ? ranking.value(p) / maxValue : 0,
                               last: p.id == rows.last?.id)
                }
            }
            .padding(.vertical, 4)
            .glassTile(RoundedRectangle(cornerRadius: 20, style: .continuous))

            Text(footnote(ranking)).font(theme.font(0.75)).foregroundStyle(QuietText())
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
        }
        .onAppear { model.watchProcesses(true) }
        .onDisappear { model.watchProcesses(false) }
    }

    private func emptyText(_ r: ProcessRanking) -> String {
        if model.processes.isEmpty { return "Measuring…" }
        if r == .network {
            if model.netTopFailed { return "Couldn't read per-app traffic (nettop didn't answer)." }
            if model.netTopWarmingUp || model.processes.allSatisfy({ $0.netIn == 0 && $0.netOut == 0 }) {
                return model.netTopWarmingUp ? "Measuring…" : "No app is using the network right now."
            }
        }
        return "Nothing is using the \(r.title) right now."
    }

    /// Glass segmented control (the system one can't take the panel's look).
    private var rankingPicker: some View {
        HStack(spacing: 2) {
            ForEach(ProcessRanking.allCases) { r in
                let on = r == model.activityRanking
                Button { withAnimation(.snappy(duration: 0.22)) { model.activityRanking = r } } label: {
                    Text(r.title).font(theme.font(0.85, weight: on ? .semibold : .regular))
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .background {
                            if on { Capsule().fill(Color.white.opacity(0.9)).shadow(color: .black.opacity(0.08), radius: 2, y: 1) }
                        }
                        .foregroundStyle(on ? Color.black : Color.primary)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .pageTile(Capsule(), fill: Color.primary.opacity(0.08))
    }

    @ViewBuilder
    private func summary(_ r: ProcessRanking) -> some View {
        let (value, label): (String, String) = {
            switch r {
            case .cpu: return (Format.percent(model.cpu.total), "of all cores in use")
            case .memory: return (model.memory.map { "\(Format.memory($0.used)) of \(Format.memory($0.total))" } ?? "–", "in use")
            case .gpu: return (model.gpu.map(Format.percent) ?? "–", "GPU busy")
            case .energy:
                let w = model.processes.reduce(0) { $0 + $1.power }
                return (String(format: "%.1f W", w), "used by apps")
            case .network:
                return ("↓" + Format.rate(model.network.inPerSecond) + "  ↑" + Format.rate(model.network.outPerSecond), "all apps")
            }
        }()
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(value).font(theme.font(1.5, weight: .semibold)).monospacedDigit()
            Text(label).font(theme.font(0.85)).foregroundStyle(QuietText())
            Spacer()
        }
        .padding(.horizontal, 6)
    }

    private func footnote(_ r: ProcessRanking) -> String {
        switch r {
        case .cpu: return "100% means one full core. Updates every few seconds."
        case .memory: return "Memory each app has in use, like Activity Monitor's Memory column."
        case .gpu: return "Share of GPU time each app used since the last update."
        case .energy: return "Estimated power each app is drawing."
        case .network: return "Download and upload speed of each app, measured with macOS's nettop while this list is open."
        }
    }
}

private struct ProcessRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let process: ProcessUsage
    let ranking: ProcessRanking
    let fraction: Double
    let last: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(process.name).font(theme.font(0.9)).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(ranking.label(process)).font(theme.font(0.85, weight: .semibold)).monospacedDigit()
                }
                GeometryReader { g in
                    Capsule().fill(theme.accentColor.opacity(0.85))
                        .frame(width: max(3, g.size.width * min(1, fraction)))
                }
                .frame(height: 3)
            }
            Button { model.quitProcess(process) } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(QuietText())
            }
            .buttonStyle(PressStyle())
            .help("Quit \(process.name)")
            .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 12).frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(hovering ? 0.06 : 0)).padding(.horizontal, 4))
        .overlay(alignment: .bottom) {
            if !last { Divider().padding(.leading, 44).opacity(0.5) }
        }
        .onHover { hovering = $0 }
    }

    @ViewBuilder
    private var icon: some View {
        if let img = AppIconCache.icon(for: process.pid) {
            Image(nsImage: img).resizable()
        } else {
            Image(systemName: "gearshape.2.fill").foregroundStyle(QuietText()).font(.system(size: 13))
        }
    }
}

/// Looking up an app's icon reads files from disk, so each one is fetched once.
@MainActor
enum AppIconCache {
    private static var icons: [pid_t: NSImage?] = [:]
    static func icon(for pid: pid_t) -> NSImage? {
        if let cached = icons[pid] { return cached }
        let image = NSRunningApplication(processIdentifier: pid)?.icon
        if icons.count > 400 { icons.removeAll() }
        icons[pid] = image
        return image
    }
}
