import AppKit
import SwiftUI
import UniformTypeIdentifiers
import MantleCore
import MantleSystem

struct TrackpadSettingsPane: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var pad = TrackpadController.shared
    @State private var edge: PadEdge = .right
    /// Read when the pane opens. 0 is "Do Nothing"; missing means macOS's default action.
    @State private var globeActs = false

    private var config: Binding<PadEdgeConfig> {
        Binding(get: { model.settings.trackpad[edge] }, set: { model.settings.trackpad[edge] = $0 })
    }

    var body: some View {
        let t = model.settings.trackpad
        Form {
            Section {
                Toggle("Hold a key to use the trackpad as controls", isOn: $model.settings.trackpad.enabled)
                Picker("Key to hold", selection: $model.settings.trackpad.holdKey) {
                    ForEach(PadHoldKey.allCases) { Text($0.title).tag($0) }
                }
                if let p = pad.problem {
                    Text(p).font(.caption).foregroundStyle(.red)
                } else if t.enabled && !model.accessibilityGranted {
                    HStack {
                        Text("Needs Accessibility, to notice the key and hold the pointer still.").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Allow…") { model.repairPermission(.accessibility) }
                    }
                }
                if t.holdKey == .fn && globeActs {
                    HStack {
                        Text("If letting go of 🌐 also opens emoji or switches the keyboard, set “Press 🌐 key to” to Do Nothing.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Keyboard Settings…") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
                        }
                    }
                }
                Text("Mantle reads the trackpad only while the key is held, and only sees that the key is down, never what you type.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Layout") {
                PadDrawing(settings: t, selected: edge)
                    .overlay {
                        GeometryReader { g in
                            Color.clear.contentShape(Rectangle()).onTapGesture { p in
                                let x = p.x / g.size.width, y = 1 - p.y / g.size.height
                                if let e = PadGesture.edges(x: x, y: y).first { edge = e }
                            }
                        }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.primary.opacity(0.05)))
                    .frame(maxWidth: .infinity)
                Picker("Edge", selection: $edge) {
                    ForEach([PadEdge.left, .top, .right, .bottom]) { Text($0.rawValue.capitalized).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Works as", selection: config.kind) {
                    Text("Slider").tag(PadEdgeConfig.Kind.slide)
                    Text("Buttons").tag(PadEdgeConfig.Kind.buttons)
                    Text("Off").tag(PadEdgeConfig.Kind.off)
                }
                switch t[edge].kind {
                case .off: EmptyView()
                case .slide:
                    Picker("Sliding changes", selection: config.slide) {
                        ForEach(PadSlide.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    if t[edge].slide == .media {
                        Text("Works with Music and Spotify. macOS asks once to let Mantle control the player.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                case .buttons:
                    Stepper("Buttons: \(t[edge].buttons.count)", value: Binding(
                        get: { t[edge].buttons.count },
                        set: { model.settings.trackpad[edge].setButtonCount($0) }), in: PadEdgeConfig.buttonRange)
                    ForEach(t[edge].buttons.indices, id: \.self) { i in buttonRow(i) }
                }
            }
            Section {
                Toggle("Show the trackpad map while holding the key", isOn: $model.settings.trackpad.showMap)
                Toggle("Tap back on each step", isOn: $model.settings.trackpad.haptics)
                Button("Reset Layout") {
                    let d = TrackpadSettings()
                    for e in PadEdge.allCases { model.settings.trackpad[e] = d[e] }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { refreshGlobe() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshGlobe() }
    }

    private func refreshGlobe() {
        CFPreferencesAppSynchronize("com.apple.HIToolbox" as CFString)
        let v = CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString) as? NSNumber
        globeActs = v?.intValue != 0
    }

    private func buttonRow(_ i: Int) -> some View {
        let current = model.settings.trackpad[edge].buttons[i]
        return LabeledContent("Button \(i + 1)") {
            HStack(spacing: 8) {
                PadTapIcon(action: current, size: 12).frame(width: 22, height: 20)
                Menu(PadApps.title(current)) {
                    Button("Open App…") { chooseApp(i) }
                    Divider()
                    ForEach(PadTap.simple, id: \.self) { a in
                        Button { model.settings.trackpad[edge].buttons[i] = a } label: { Label(a.title, systemImage: a.symbol) }
                    }
                }
                .frame(width: 210)
            }
        }
    }

    /// Picking the app here is what allows a button to open it.
    private func chooseApp(_ i: Int) {
        let edge = edge
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier, model.settings.trackpad[edge].buttons.indices.contains(i) else {
            return model.showToast("That app can't be used here", warning: true, settings: "trackpad")
        }
        model.settings.trackpad[edge].buttons[i] = .app(bundleID: id)
    }
}
