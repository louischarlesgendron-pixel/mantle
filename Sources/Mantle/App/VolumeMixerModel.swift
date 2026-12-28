import SwiftUI
import AppKit
import MantleCore
import MantleSystem

/// The Volume Mixer: one slider per app that uses sound. Levels are remembered per app and
/// come back whenever that app plays again.
@MainActor
final class VolumeMixerModel: ObservableObject {
    @Published private(set) var apps: [MixerApp] = []
    /// Shown at the top of the page when something went wrong (permission, macOS version).
    @Published private(set) var problem: String?
    /// The page is on screen: refresh the list more often.
    var watching = false { didSet { if watching { refresh() } } }

    private let engine = AppVolumeEngine()
    private var tick = 0

    var isSupported: Bool { AppVolumeEngine.isSupported }

    private var levels: [String: Double] { AppModel.shared.settings.appVolumes }

    func level(_ id: String) -> Double { levels[id] ?? 1 }

    /// How many apps are changed from 100%.
    var adjustedCount: Int { levels.count }

    /// Called every second by the app. Cheap: reads a process list, nothing more.
    func heartbeat() {
        tick += 1
        // While the page is open, every second; otherwise every 3 s and only if a level is set.
        guard watching || (!levels.isEmpty && tick % 3 == 0) else { return }
        refresh()
    }

    func refresh() {
        guard isSupported else {
            problem = "Per-app volume needs macOS 14.2 or later."
            return
        }
        let list = MixerGrouping.group(AudioProcesses.list(), apps: AudioProcesses.runningApps(),
                                       ownBundleID: Bundle.main.bundleIdentifier)
        if list != apps { apps = list }
        applyLevels()
        // A tap that never hears anything from an app that is playing is almost always a
        // missing System Audio permission. Stop it, or that app would stay silent.
        let playing = Set(apps.filter(\.isPlaying).map(\.id))
        let blocked = engine.silentTaps(playing: playing)
        if !blocked.isEmpty {
            blocked.forEach(engine.stop)
            blockedIDs.formUnion(blocked)
            setProblem("Mantle isn't allowed to adjust app audio. Turn on Mantle in System Settings › Privacy & Security › Screen & System Audio Recording (System Audio Recording Only).")
        }
    }

    /// Apps whose tap was stopped for lack of permission; retried when a level changes.
    private var blockedIDs = Set<String>()

    func setLevel(_ value: Double, for app: MixerApp) {
        let v = MixerLevel.snapped(value)
        var s = AppModel.shared.settings
        if MixerLevel.isNeutral(v) { s.appVolumes[app.id] = nil } else { s.appVolumes[app.id] = v }
        if s.appVolumes != AppModel.shared.settings.appVolumes { AppModel.shared.settings = s }
        blockedIDs.remove(app.id)
        if blockedIDs.isEmpty, problem?.hasPrefix("Mantle isn't allowed") == true { problem = nil }
        applyLevels()
    }

    func toggleMute(_ app: MixerApp) {
        setLevel(level(app.id) == 0 ? 1 : 0, for: app)
    }

    func resetAll() {
        AppModel.shared.settings.appVolumes = [:]
        blockedIDs.removeAll()
        problem = nil
        applyLevels()
    }

    func shutdown() { engine.stopAll() }

    private func applyLevels() {
        let usable = levels.filter { !blockedIDs.contains($0.key) }
        let errors = engine.apply(levels: usable, apps: apps)
        if let first = errors.first {
            let name = apps.first { $0.id == first.key }?.name ?? "an app"
            setProblem("Couldn't change \(name)'s volume: \(first.value)")
        } else if problem?.hasPrefix("Couldn't change") == true {
            problem = nil
        }
    }

    private func setProblem(_ text: String) {
        if problem != text { problem = text }
    }

    /// System Settings shows Mantle on but taps still hear nothing: the switch is an older
    /// copy's. Clear Mantle's entry and try again, so macOS asks fresh for this copy.
    func repairPermission() {
        PrivacyReset.reset(.audioCapture)
        blockedIDs.removeAll()
        problem = nil
        applyLevels()
    }

    static func openAudioPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
    }

    func icon(for app: MixerApp) -> NSImage? {
        if let pid = app.appPID, let running = NSRunningApplication(processIdentifier: pid) { return running.icon }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return nil
    }
}

// MARK: - Views

/// Home row: who's playing, and a way into the mixer.
struct MixerRow: View {
    @ObservedObject var mixer: VolumeMixerModel
    var open: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.liquidLook) private var liquid

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: "slider.vertical.3").font(.system(size: 15, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Volume Mixer").font(theme.font(0.92, weight: .semibold))
                    Text(subtitle).font(theme.font(0.75)).foregroundStyle(QuietText()).lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack(spacing: -6) {
                    ForEach(mixer.apps.filter(\.isPlaying).prefix(4)) { app in
                        if let icon = mixer.icon(for: app) {
                            Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                        }
                    }
                }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(QuietText())
            }
            .padding(.horizontal, liquid ? 16 : 12).frame(height: liquid ? LiquidTuning.cell : 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .glassTile(Capsule(style: .continuous))
        .onAppear { mixer.refresh() }
    }

    private var subtitle: String {
        let playing = mixer.apps.filter(\.isPlaying)
        let adjusted = mixer.adjustedCount
        switch (playing.count, adjusted) {
        case (0, 0): return "Set how loud each app plays"
        case (0, _): return "\(adjusted) app\(adjusted == 1 ? "" : "s") adjusted"
        case (1, _): return "\(playing[0].name) is playing"
        default: return "\(playing.count) apps playing"
        }
    }
}

struct MixerPage: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        MixerList(mixer: model.mixer)
    }
}

private struct MixerList: View {
    @ObservedObject var mixer: VolumeMixerModel
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: theme.cardSpacing) {
            SoundRow()
            if let problem = mixer.problem {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange).font(theme.font(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                        if problem.hasPrefix("Mantle isn't allowed") {
                            HStack(spacing: 14) {
                                Button("Open Privacy Settings") { VolumeMixerModel.openAudioPrivacySettings() }
                                Button("Already on? Reset and ask again") { mixer.repairPermission() }
                            }
                            .buttonStyle(.borderless).font(theme.font(0.85, weight: .semibold))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if mixer.isSupported {
                if mixer.apps.isEmpty {
                    Card {
                        VStack(spacing: 6) {
                            Image(systemName: "speaker.slash").font(.system(size: 22)).foregroundStyle(QuietText())
                            Text("No apps are using sound").foregroundStyle(QuietText())
                            Text("Play something and it shows up here.").font(theme.font(0.8)).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                } else {
                    VStack(spacing: 6) {
                        ForEach(mixer.apps) { app in MixerAppRow(mixer: mixer, app: app) }
                    }
                    .animation(.snappy, value: mixer.apps.map(\.id))
                }
                HStack {
                    Text("Up to 200% boosts quiet apps. 100% leaves the app untouched.")
                        .font(theme.font(0.72)).foregroundStyle(QuietText())
                    Spacer()
                    if mixer.adjustedCount > 0 {
                        Button("Reset All") { mixer.resetAll() }.buttonStyle(.borderless).font(theme.font(0.8))
                    }
                }
            }
        }
        .onAppear { mixer.watching = true }
        .onDisappear { mixer.watching = false }
    }
}

private struct MixerAppRow: View {
    @ObservedObject var mixer: VolumeMixerModel
    let app: MixerApp
    @Environment(\.theme) private var theme
    @State private var dragging: Double?

    var body: some View {
        let level = dragging ?? mixer.level(app.id)
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Group {
                    if let icon = mixer.icon(for: app) {
                        Image(nsImage: icon).resizable()
                    } else {
                        Image(systemName: app.id == MixerGrouping.webContentID ? "globe" : "app.dashed")
                            .resizable().scaledToFit().padding(3).foregroundStyle(QuietText())
                    }
                }
                .frame(width: 22, height: 22)
                Text(app.name).font(theme.font(0.9, weight: .semibold)).lineLimit(1)
                if app.isPlaying {
                    Image(systemName: "waveform").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(theme.accentColor)
                        .symbolEffect(.variableColor.iterative, options: .repeating)
                        .help("Playing now")
                }
                Spacer()
                Text(MixerLevel.label(level)).font(theme.font(0.8)).monospacedDigit()
                    .foregroundStyle(MixerLevel.isNeutral(level) ? Color.secondary : (level > 1 ? Color.orange : theme.accentColor))
            }
            HStack(spacing: 8) {
                Button { mixer.toggleMute(app) } label: {
                    Image(systemName: level == 0 ? "speaker.slash.fill" : level > 1 ? "speaker.wave.3.fill" : "speaker.wave.2.fill")
                        .frame(width: 18)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.borderless)
                .help(level == 0 ? "Unmute" : "Mute")
                MixerSlider(value: level) { v, done in
                    if done { dragging = nil; mixer.setLevel(v, for: app) } else {
                        dragging = MixerLevel.snapped(v)
                        mixer.setLevel(v, for: app)
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glassTile(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contextMenu {
            Button("Set to 100%") { mixer.setLevel(1, for: app) }
            Button("Mute") { mixer.setLevel(0, for: app) }
        }
    }
}

/// A 0–200% slider with a tick at 100% (where it snaps), and a warmer fill above it.
private struct MixerSlider: View {
    var value: Double
    var onChange: (_ value: Double, _ done: Bool) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let x = w * value / MixerLevel.range.upperBound
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12)).frame(height: 6)
                Capsule().fill(value > 1 ? AnyShapeStyle(LinearGradient(colors: [theme.accentColor, .orange],
                                                                        startPoint: .leading, endPoint: .trailing))
                                         : AnyShapeStyle(theme.accentColor))
                    .frame(width: max(6, x), height: 6)
                Rectangle().fill(Color.primary.opacity(0.35)).frame(width: 1.5, height: 12).offset(x: w / 2 - 0.75)
                Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .frame(width: 16, height: 16).offset(x: min(max(0, x - 8), w - 16))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in onChange(level(at: v.location.x, width: w), false) }
                .onEnded { v in onChange(level(at: v.location.x, width: w), true) })
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue(MixerLevel.label(value))
        .accessibilityAdjustableAction { dir in
            onChange(MixerLevel.clamp(value + (dir == .increment ? 0.1 : -0.1)), true)
        }
    }

    private func level(at x: CGFloat, width: CGFloat) -> Double {
        MixerLevel.clamp(Double(x / max(1, width)) * MixerLevel.range.upperBound)
    }
}
