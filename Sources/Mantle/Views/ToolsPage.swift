import SwiftUI
import MantleCore
import MantleSystem

struct ToolsPage: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @State private var confirmTrash = false
    @State private var linkInput = ""

    private var enabled: Set<FeatureID> { model.settings.enabledFeatures }

    var body: some View {
        VStack(spacing: theme.cardSpacing) {
            if enabled.contains(.keepAwake) { keepAwakeCard }
            if enabled.contains(.toggles) { togglesCard }
            if enabled.contains(.colorPicker) || enabled.contains(.cleanURL) { utilitiesCard }
            if enabled.contains(.quitApps) { quitAppsCard }
        }
        .onAppear { model.refreshRunningApps() }
        .confirmationDialog("Empty the Trash?", isPresented: $confirmTrash) {
            Button("Empty Trash", role: .destructive) { model.run(.emptyTrash) }
        } message: {
            Text("Items in the Trash are deleted for good.")
        }
    }

    private var keepAwakeCard: some View {
        Card("Keep Awake", symbol: model.keepAwakeActive ? "cup.and.saucer.fill" : "cup.and.saucer") {
            if model.keepAwakeActive {
                HStack {
                    Text(model.keepAwakeRemaining.map { "Awake for \(Format.countdown(seconds: $0))" } ?? "Awake until you turn it off")
                        .monospacedDigit()
                    Spacer()
                    Button("Stop") { model.stopKeepAwake() }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(KeepAwakeDuration.allCases) { d in
                        // The full name doesn't fit a third of the page.
                        Button(d == .indefinite ? "No limit" : d.title) { model.startKeepAwake(d) }
                            .help(d.title)
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            Toggle("Keep the display on too", isOn: $model.settings.keepAwakePreventDisplaySleep)
                .font(theme.font(0.88))
        }
    }

    private var togglesCard: some View {
        Card("Quick Toggles", symbol: "switch.2") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(QuickAction.allCases) { action in
                    TileButton(title: action.title, symbol: action.symbol,
                               isOn: action.isToggle && model.isOn(action)) {
                        if action.needsConfirmation { confirmTrash = true } else { model.run(action) }
                    }
                }
                EjectTile(net: model.net)
            }
        }
    }

    private var utilitiesCard: some View {
        Card("Utilities", symbol: "wrench.adjustable") {
            if enabled.contains(.colorPicker) {
                HStack {
                    Button {
                        model.pickColor()
                    } label: {
                        Label("Pick a Color", systemImage: "eyedropper")
                    }
                    Spacer()
                    Picker("", selection: $model.settings.colorFormat) {
                        ForEach(ColorFormat.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 100)
                }
            }
            if enabled.contains(.cleanURL) {
                Button {
                    model.cleanClipboardLink()
                } label: {
                    Label("Clean Link on Clipboard", systemImage: "link")
                }
                Toggle("Clean links automatically when copied", isOn: $model.settings.autoCleanCopiedLinks)
                    .font(theme.font(0.88))
            }
        }
        .buttonStyle(.borderless)
    }

    private var quitAppsCard: some View {
        Card("Open Apps", symbol: "xmark.app",
             trailing: AnyView(Button { model.refreshRunningApps() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless))) {
            ForEach(model.runningApps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) { app in
                HStack {
                    if let icon = RunningApps.icon(pid: app.pid) {
                        Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                    }
                    Text(app.name).lineLimit(1)
                    if app.isFrontmost { Text("front").font(theme.font(0.7)).foregroundStyle(QuietText()) }
                    Spacer()
                    Button { model.quit([app]) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(QuietText())
                        .help("Quit \(app.name)")
                }
            }
            HStack {
                Button("Quit All but Front App") { model.quitAll(butFrontmost: true) }
                Spacer()
                Button("Quit All", role: .destructive) { model.quitAll(butFrontmost: false) }
            }
            .buttonStyle(.borderless)
            .font(theme.font(0.88))
        }
    }
}

struct ScratchpadPage: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: theme.cardSpacing) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(model.scratchpad.tabs) { tab in
                        let selected = tab.id == model.scratchpad.selectedID
                        HStack(spacing: 4) {
                            Text(tab.title).lineLimit(1)
                            if selected && model.scratchpad.tabs.count > 1 {
                                Button {
                                    model.mutateScratchpad { $0.closeTab(tab.id) }
                                } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                                    .buttonStyle(.borderless)
                            }
                        }
                        .font(theme.font(0.85))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .pageTile(Capsule(), fill: selected ? theme.accentColor.opacity(0.18) : Color.primary.opacity(0.06), hovered: selected)
                        .onTapGesture { model.mutateScratchpad { $0.select(tab.id) } }
                    }
                    Button {
                        model.mutateScratchpad { $0.addTab() }
                    } label: { Image(systemName: "plus") }
                        .buttonStyle(.borderless)
                        .disabled(model.scratchpad.tabs.count >= Scratchpad.maxTabs)
                }
            }
            TextEditor(text: Binding(
                get: { model.scratchpad.selected.text },
                set: { model.updateNote($0) }
            ))
            .font(theme.font(1.0))
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(minHeight: 280)
            .pageTile(radius: theme.cardCornerRadius, fill: theme.cardFill?.color ?? Color.primary.opacity(0.05))
            HStack {
                Text("Saved automatically").font(theme.font(0.78)).foregroundStyle(QuietText())
                Spacer()
                Button("Copy Note") {
                    model.pasteboard.write(text: model.scratchpad.selected.text)
                    model.showToast("Note copied", page: .notes)
                }
                .buttonStyle(.borderless)
                .font(theme.font(0.85))
            }
        }
    }
}

/// Ejects external drives, SD cards and disk images; says "Ejecting…" while it works.
private struct EjectTile: View {
    @ObservedObject var net: NetworkToolsModel

    var body: some View {
        TileButton(title: net.ejecting ? "Ejecting…" : "Eject Disks", symbol: "eject.fill", isOn: net.ejecting) {
            net.ejectAll()
        }
        .disabled(net.ejecting)
    }
}
