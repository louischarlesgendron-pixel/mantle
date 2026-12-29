import AppKit
import SwiftUI
import UniformTypeIdentifiers
import MantleCore
import MantleSystem

struct TrackpadSettingsPane: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var pad = TrackpadController.shared
    /// The part of the map being changed. nil is the middle.
    @State private var spot: PadEdge? = .right
    /// Whose layout is being changed. nil is the one for every other app.
    @State private var app: String?
    /// Read when the pane opens. 0 is "Do Nothing"; missing means macOS's default action.
    @State private var globeActs = false

    private var layout: Binding<PadLayout> {
        let app = app
        return Binding(get: { model.settings.trackpad.layout(for: app) }, set: { new in
            if let app {
                // Gone meanwhile (removed): nothing to change.
                if let i = model.settings.trackpad.appLayouts.firstIndex(where: { $0.bundleID == app }) { model.settings.trackpad.appLayouts[i].layout = new }
            } else { model.settings.trackpad.layout = new }
        })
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
                Text("Mantle reads the trackpad only while the key is held or the sketch or scale is open. It sees that the key is down, never what you type.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("Layout for", selection: $app) {
                    Text(t.appLayouts.isEmpty ? "Every app" : "All other apps").tag(String?.none)
                    ForEach(t.appLayouts) { Text(PadApps.title(.app(bundleID: $0.bundleID))).tag(Optional($0.bundleID)) }
                }
                HStack {
                    Text("An app can have its own layout, such as tabs for a browser. It takes over while that app is in front.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if let app {
                        Button("Remove") {
                            self.app = nil
                            model.settings.trackpad.appLayouts.removeAll { $0.bundleID == app }
                        }
                    }
                    Button("Add App…", action: addApp)
                }
                PadDrawing(layout: layout.wrappedValue, selected: spot, middleSelected: spot == nil)
                    .overlay {
                        GeometryReader { g in
                            Color.clear.contentShape(Rectangle()).onTapGesture { p in
                                spot = PadGesture.edges(x: p.x / g.size.width, y: 1 - p.y / g.size.height).first
                            }
                        }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.primary.opacity(0.05)))
                    .frame(maxWidth: .infinity)
                Picker("Part", selection: $spot) {
                    ForEach([PadEdge.left, .top, .right, .bottom]) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                    Text("Middle").tag(PadEdge?.none)
                }
                .pickerStyle(.segmented)
                if let spot { edgeRows(spot) } else {
                    Picker("Touching the middle opens", selection: layout.middle) {
                        ForEach(PadMiddle.allCases) { Text($0.tool?.title ?? "Nothing").tag($0) }
                    }
                }
                Button("Reset This Layout") { layout.wrappedValue = app.map { PadLayout().suggested(for: $0) } ?? PadLayout() }
            } header: { Text("Layout") }

            Section {
                Toggle("Finer changes toward the middle", isOn: $model.settings.trackpad.precision)
                Text("Slide along an edge for big changes. Move your finger inward while sliding and the same movement changes less.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Show the trackpad map while holding the key", isOn: $model.settings.trackpad.showMap)
            } header: { Text("Sliders and map") }

            Section {
                Toggle("Clicks you can feel", isOn: $model.settings.trackpad.haptics.enabled)
                if t.haptics.enabled {
                    Picker("Strength", selection: $model.settings.trackpad.haptics.strength) {
                        ForEach(PadHaptics.Strength.allCases) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("A click every", selection: $model.settings.trackpad.haptics.step) {
                        ForEach(PadHaptics.steps, id: \.self) { Text("\($0)%").tag($0) }
                    }
                    Toggle("On buttons", isOn: $model.settings.trackpad.haptics.onButtons)
                    Toggle("In the app wheel and other tools", isOn: $model.settings.trackpad.haptics.onTools)
                    HStack {
                        Text("Keep a finger on the trackpad to feel it.").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Try It") { pad.tryClicks() }
                    }
                }
            } header: { Text("Clicks") }

            Section {
                Stepper("Up to \(t.wheelSize) apps", value: $model.settings.trackpad.wheelSize, in: AppWheel.sizes)
                Picker("Order", selection: $model.settings.trackpad.wheelByName) {
                    Text("Last used first").tag(false)
                    Text("By name").tag(true)
                }
            } header: { Text("App Wheel") }

            Section {
                Picker("Grid", selection: $model.settings.trackpad.grid) { ForEach(PadGrid.allCases) { Text($0.title).tag($0) } }
            } header: { Text("Place Window") }

            Section {
                Picker("Longest time", selection: $model.settings.trackpad.timerMax) {
                    ForEach(TrackpadSettings.timerMaxes, id: \.self) { Text($0 < 60 ? "\($0) minutes" : $0 == 60 ? "1 hour" : $0 == 90 ? "1½ hours" : "\($0 / 60) hours").tag($0) }
                }
                Picker("Steps of", selection: $model.settings.trackpad.timerStep) {
                    ForEach(TrackpadSettings.timerSteps, id: \.self) { Text($0 == 1 ? "1 minute" : "\($0) minutes").tag($0) }
                }
                Toggle("Show the time left beside the notch", isOn: $model.settings.trackpad.timerInNotch)
            } header: { Text("Flick Timer") }

            Section {
                Picker("Ink", selection: $model.settings.trackpad.inkColor) { ForEach(PadInkColor.allCases) { Text($0.title).tag($0) } }
                LabeledContent("Pen width") {
                    Slider(value: $model.settings.trackpad.inkWidth, in: 1...8, step: 0.5).frame(width: 200)
                }
                HStack {
                    Text("Sketches are copied without a background, and kept out of clipboard histories.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Sketch") { PadPanelController.shared.open(.sketch) }
                }
            } header: { Text("Quick Sketch") }

            Section {
                LabeledContent("Object of known weight") {
                    HStack(spacing: 6) {
                        TextField("", value: Binding(get: { model.settings.trackpad.scaleKnownGrams },
                                                     set: { model.settings.trackpad.scaleKnownGrams = min(max($0.isFinite ? $0 : 200, 1), 5000) }),
                                  format: .number.precision(.fractionLength(0...1)))
                            .labelsHidden().multilineTextAlignment(.trailing).frame(width: 70)
                        Text("g")
                    }
                }
                HStack {
                    Text("Experimental. macOS doesn't say what the trackpad's pressure means, so Mantle learns it from an object you know. Don't rest anything heavy, sharp or wet on the trackpad.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if t.scaleGramsPerUnit != nil { Button("Forget Setup") { model.settings.trackpad.scaleGramsPerUnit = nil } }
                    Button("Open Scale") { PadPanelController.shared.open(.scale) }
                }
            } header: { Text("Trackpad Scale") }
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

    @ViewBuilder private func edgeRows(_ edge: PadEdge) -> some View {
        let c = layout.wrappedValue[edge]
        Picker("Works as", selection: layout[edge].kind) {
            Text("Slider").tag(PadEdgeConfig.Kind.slide)
            Text("Buttons").tag(PadEdgeConfig.Kind.buttons)
            Text("Off").tag(PadEdgeConfig.Kind.off)
        }
        switch c.kind {
        case .off: EmptyView()
        case .slide:
            Picker("Sliding changes", selection: layout[edge].slide) {
                ForEach(PadSlide.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            if let note = Self.note(c.slide) { Text(note).font(.caption).foregroundStyle(.secondary) }
        case .buttons:
            Stepper("Buttons: \(c.buttons.count)", value: Binding(
                get: { layout.wrappedValue[edge].buttons.count },
                set: { layout.wrappedValue[edge].setButtonCount($0) }), in: PadEdgeConfig.buttonRange)
            ForEach(c.buttons.indices, id: \.self) { buttonRow(edge, $0) }
        }
    }

    private static func note(_ s: PadSlide) -> String? {
        switch s {
        case .media: return "Works with Music and Spotify. macOS asks once to let Mantle control the player."
        case .fans: return "Needs Mantle's fan helper. All the way down gives the fans back to macOS."
        case .tabs: return "Presses Control-Tab in the app in front."
        case .timeline: return "Presses the left and right arrow keys, which most video editors use to move by a frame."
        case .volume, .brightness, .timer: return nil
        }
    }

    private func buttonRow(_ edge: PadEdge, _ i: Int) -> some View {
        let buttons = layout.wrappedValue[edge].buttons
        let current = buttons.indices.contains(i) ? buttons[i] : .none
        func item(_ a: PadTap) -> some View {
            Button { set(a, edge, i, in: layout) } label: { Label(a.title, systemImage: a.symbol) }
        }
        return LabeledContent("Button \(i + 1)") {
            HStack(spacing: 8) {
                PadTapIcon(action: current, size: 12).frame(width: 22, height: 20)
                Menu(PadApps.title(current)) {
                    Button("Open App…") { chooseApp(edge, i) }
                    Menu("Trackpad Tool") { ForEach(PadTool.allCases) { item(.tool($0)) } }
                    Menu("Shortcut for the App in Front") { ForEach(PadKey.allCases) { item(.key($0)) } }
                    Divider()
                    ForEach(PadTap.simple, id: \.self) { item($0) }
                }
                .frame(width: 210)
            }
        }
    }

    private func set(_ a: PadTap, _ edge: PadEdge, _ i: Int, in layout: Binding<PadLayout>) {
        if layout.wrappedValue[edge].buttons.indices.contains(i) { layout.wrappedValue[edge].buttons[i] = a }
    }

    private func pickApp() -> String? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let id = Bundle(url: url)?.bundleIdentifier, PadTap.isValidBundleID(id) else {
            model.showToast("That app can't be used here", warning: true, settings: "trackpad")
            return nil
        }
        return id
    }

    /// Picking the app here is what allows a button to open it.
    private func chooseApp(_ edge: PadEdge, _ i: Int) {
        let layout = layout
        if let id = pickApp() { set(.app(bundleID: id), edge, i, in: layout) }
    }

    private func addApp() {
        guard let id = pickApp() else { return }
        if !model.settings.trackpad.appLayouts.contains(where: { $0.bundleID == id }) {
            model.settings.trackpad.appLayouts.append(PadAppLayout(bundleID: id, layout: model.settings.trackpad.layout.suggested(for: id)))
        }
        app = id
    }
}
