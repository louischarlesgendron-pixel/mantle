import SwiftUI
import AppKit
import MantleCore
import MantleSystem

// MARK: - Now Playing

struct NowPlayingCard: View {
    @ObservedObject var controller: NowPlayingController
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            artwork
            VStack(alignment: .leading, spacing: 3) {
                if let i = controller.info {
                    Text(i.title).font(theme.font(0.95, weight: .semibold)).lineLimit(1)
                    Text(i.artist).font(theme.font(0.82)).foregroundStyle(QuietText()).lineLimit(1)
                    progress(i)
                } else if let denied = controller.permissionDenied {
                    Text("Allow Mantle to control \(denied.rawValue)").font(theme.font(0.88, weight: .semibold)).lineLimit(1)
                    Button("Open Privacy settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                    }
                    .buttonStyle(.plain).font(theme.font(0.8)).foregroundStyle(theme.accentColor)
                } else {
                    Text("Not Playing").font(theme.font(0.95, weight: .semibold))
                    Text("Play something in Spotify or Music").font(theme.font(0.8)).foregroundStyle(QuietText()).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            controls
        }
        .padding(10)
        .frame(height: 74)
        .glassTile(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var artwork: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.08))
            if let img = controller.info?.artwork {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note").font(.system(size: 20, weight: .semibold)).foregroundStyle(QuietText())
            }
        }
        .frame(width: 54, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture { controller.openPlayer() }
        .help(controller.info.map { "Open \($0.player.rawValue)" } ?? "")
    }

    /// Moves smoothly between reads while playing.
    private func progress(_ i: NowPlayingInfo) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let elapsed = i.isPlaying ? ctx.date.timeIntervalSince(i.readAt) : 0
            let pos = min(i.duration, i.position + max(0, elapsed))
            HStack(spacing: 6) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.12))
                        Capsule().fill(Color.primary.opacity(0.7))
                            .frame(width: i.duration > 0 ? g.size.width * pos / i.duration : 0)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                        guard i.duration > 0 else { return }
                        controller.seek(to: i.duration * min(1, max(0, v.location.x / g.size.width)))
                    })
                }
                .frame(height: 4)
                Text(Format.countdown(seconds: max(0, i.duration - pos))).font(theme.font(0.7)).foregroundStyle(QuietText()).monospacedDigit()
            }
            .padding(.top, 3)
        }
    }

    private var controls: some View {
        HStack(spacing: 2) {
            button("backward.fill", .previous, size: 13)
            button(controller.info?.isPlaying == true ? "pause.fill" : "play.fill", .playPause, size: 18)
            button("forward.fill", .next, size: 13)
        }
    }

    private func button(_ symbol: String, _ c: NowPlayingController.Command, size: CGFloat) -> some View {
        Button { controller.send(c) } label: {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: 40)
        }
        .buttonStyle(PressStyle())
    }
}

// MARK: - Sound and brightness

/// A Control Center slider: a glass capsule that fills from the left, symbol inside.
struct GlassSlider: View {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme
    let symbol: String
    var value: Double
    var onChange: (Double) -> Void
    var onSymbolTap: (() -> Void)?

    @State private var dragging: Double?
    @Environment(\.nativeLook) private var native

    var body: some View {
        if native { nativeBody } else { classicBody }
    }

    /// Control Center (macOS 26): small symbol, a thin white line, a bigger symbol.
    private var nativeBody: some View {
        let shown = dragging ?? value
        return HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 20)
                .contentTransition(.symbolEffect(.replace))
                .contentShape(Rectangle())
                .onTapGesture { onSymbolTap?() }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.22)).frame(height: dragging == nil ? 5 : 8)
                    Capsule().fill(Color.white)
                        .frame(width: max(5, g.size.width * shown), height: dragging == nil ? 5 : 8)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let x = min(1, max(0, v.location.x / g.size.width))
                        dragging = x
                        onChange(x)
                    }
                    .onEnded { _ in dragging = nil })
            }
            Image(systemName: maxSymbol)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 24)
        }
        .foregroundStyle(.white)
        .frame(height: 30)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: dragging == nil)
        .animation(dragging == nil ? .smooth(duration: 0.2) : nil, value: shown)
    }

    /// The symbol at the loud / bright end.
    private var maxSymbol: String {
        if symbol.hasPrefix("speaker") { return "speaker.wave.3.fill" }
        if symbol.hasPrefix("sun") { return "sun.max.fill" }
        return symbol
    }

    private var classicBody: some View {
        let shown = dragging ?? value
        return GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.12 : 0.08))
                Capsule().fill(scheme == .dark ? Color.white.opacity(0.9) : Color.white)
                    .frame(width: max(36, g.size.width * shown))
                    .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(shown > 0.1 ? Color.black.opacity(0.7) : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 36, height: g.size.height)
                    .contentShape(Rectangle())
                    .onTapGesture { onSymbolTap?() }
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let x = min(1, max(0, v.location.x / g.size.width))
                    dragging = x
                    onChange(x)
                }
                .onEnded { _ in dragging = nil })
        }
        .frame(height: 30)
        .animation(dragging == nil ? .smooth(duration: 0.2) : nil, value: shown)
    }
}

struct SoundRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    private var current: AudioDevice? { model.outputs.first { $0.id == model.output } }

    var body: some View {
        HStack(spacing: 10) {
            if let v = model.volume {
                GlassSlider(symbol: speakerSymbol(v), value: model.muted ? 0 : v,
                            onChange: { model.setVolume($0) }, onSymbolTap: { model.toggleMute() })
                    .help(model.muted ? "Muted. Click the speaker to unmute." : "Volume \(Int(v * 100))%")
            } else {
                Text("This output has no volume control").font(theme.font(0.82)).foregroundStyle(QuietText())
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Menu {
                ForEach(model.outputs) { d in
                    Button { model.selectOutput(d) } label: {
                        Label(d.name, systemImage: d.id == model.output ? "checkmark" : d.symbol)
                    }
                }
                Divider()
                Button("Volume Mixer…") { model.openPage(.mixer) }
                Button("Sound Settings…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
                }
            } label: {
                Image(systemName: current?.symbol ?? "speaker.wave.2")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 34, height: 30)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
            .help("Output: \(current?.name ?? "–")")
        }
        .modifier(SliderModule(title: "Sound"))
    }

    private func speakerSymbol(_ v: Double) -> String {
        if model.muted || v == 0 { return "speaker.slash.fill" }
        return v < 0.33 ? "speaker.wave.1.fill" : v < 0.66 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }
}

/// Control Center's slider module: its name on top, the slider under it.
private struct SliderModule: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.liquidLook) private var liquid
    let title: String

    func body(content: Content) -> some View {
        if liquid {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(theme.font(1.0, weight: .semibold))
                content
            }
            .padding(.horizontal, 16).padding(.top, 9).padding(.bottom, 3)
            .frame(height: LiquidTuning.cell)
            .glassTile(RoundedRectangle(cornerRadius: 32, style: .continuous))
        } else {
            content
                .padding(.horizontal, 12).frame(height: 50)
                .glassTile(Capsule(style: .continuous))
        }
    }
}

struct BrightnessRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if let b = model.brightness {
                GlassSlider(symbol: b < 0.4 ? "sun.min.fill" : "sun.max.fill", value: b) { model.setBrightness($0) }
                    .help("Brightness \(Int(b * 100))%")
            } else {
                Text("Brightness works on the built-in display").font(theme.font(0.82)).foregroundStyle(QuietText())
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .modifier(SliderModule(title: "Display"))
    }
}

// MARK: - Timer

/// The Timer tile's label: its name, or the time left while one runs.
struct TimerTileLabel: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        if model.countdown.isActive {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(Format.countdown(seconds: model.countdown.remaining(at: ctx.date) ?? 0))
                    .font(theme.font(0.8, weight: .semibold)).monospacedDigit()
            }
        } else {
            Text("Timer").font(theme.font(0.8))
        }
    }
}

struct TimerPage: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @State private var customMinutes = 20.0

    var body: some View {
        VStack(spacing: 12) {
            if model.countdown.isActive { running } else { presets }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: model.countdown.isActive)
    }

    private var running: some View {
        VStack(spacing: 16) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let fraction = model.countdown.fraction(at: ctx.date)
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.1), lineWidth: 10)
                    Circle().trim(from: 0, to: fraction)
                        .stroke(theme.accentColor, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 1), value: fraction)
                    VStack(spacing: 2) {
                        Text(Format.countdown(seconds: model.countdown.remaining(at: ctx.date) ?? 0))
                            .font(.system(size: 36, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text(model.countdown.isPaused ? "Paused" : "Remaining").font(theme.font(0.8)).foregroundStyle(QuietText())
                    }
                }
                .frame(width: 170, height: 170)
            }
            HStack(spacing: 10) {
                roundButton("xmark", "Cancel", tint: .secondary) { model.cancelTimer() }
                roundButton("plus", "Add 1 minute", tint: .secondary) { model.addToTimer(60) }
                roundButton(model.countdown.isPaused ? "play.fill" : "pause.fill",
                            model.countdown.isPaused ? "Resume" : "Pause", tint: theme.accentColor) {
                    model.countdown.isPaused ? model.resumeTimer() : model.pauseTimer()
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .glassTile(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var presets: some View {
        VStack(spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(CountdownTimer.presets, id: \.self) { s in
                    Button { model.startTimer(s) } label: {
                        VStack(spacing: 2) {
                            Text(s >= 3600 ? "\(Int(s / 3600))" : "\(Int(s / 60))")
                                .font(.system(size: 24, weight: .semibold, design: .rounded))
                            Text(s >= 3600 ? "hour" : "min").font(theme.font(0.78)).foregroundStyle(QuietText())
                        }
                        .frame(maxWidth: .infinity).frame(height: 70)
                        .glassTile(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                }
            }
            HStack(spacing: 12) {
                Text("\(Int(customMinutes)) min").font(theme.font(0.95, weight: .semibold)).monospacedDigit().frame(width: 64, alignment: .leading)
                Slider(value: $customMinutes.snapped(to: 1, in: 1...180), in: 1...180)
                Button("Start") { model.startTimer(customMinutes * 60) }
                    .buttonStyle(PressStyle())
                    .font(theme.font(0.9, weight: .semibold)).foregroundStyle(theme.textOnAccent)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Capsule().fill(theme.accentColor))
            }
            .padding(14)
            .glassTile(RoundedRectangle(cornerRadius: 20, style: .continuous))
            Text("When time's up you'll hear a chime and see it under the notch.")
                .font(theme.font(0.78)).foregroundStyle(QuietText())
        }
    }

    private func roundButton(_ symbol: String, _ help: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .bold))
                .foregroundStyle(tint == .secondary ? Color.primary : .white)
                .frame(width: 50, height: 50)
                .background(Circle().fill(tint == .secondary ? Color.primary.opacity(0.1) : tint))
        }
        .buttonStyle(PressStyle())
        .help(help)
    }
}

// MARK: - Edit mode wiggle

/// How one control shakes while the home screen is edited, a little out of step with the others.
struct Jiggle: Equatable {
    let seed: Int
    /// Full-width controls turn less: the same angle would swing their ends too far.
    var wide = false

    var degrees: Double { wide ? 0.35 : 0.9 }
    var animation: Animation {
        .easeInOut(duration: 0.13 + Double(seed % 5) * 0.01).repeatForever(autoreverses: true).delay(Double(seed % 7) * 0.03)
    }
    static let settle = Animation.easeOut(duration: 0.15)
}

/// The iOS "jiggle" while arranging widgets. Liquid Glass tilts itself (see `LiquidTile`), so
/// there this only sways the control, which is what shows on a circle.
struct Wiggle: ViewModifier {
    @Environment(\.liquidLook) private var liquid
    let jiggle: Jiggle
    let on: Bool
    @State private var swung = false

    func body(content: Content) -> some View {
        let side: Double = on ? (swung ? 1 : -1) : 0
        content
            .environment(\.jiggle, on && liquid ? jiggle : nil)
            .rotationEffect(.degrees(liquid ? 0 : side * jiggle.degrees))
            .offset(x: liquid ? side * 0.5 : 0, y: side * (jiggle.seed % 2 == 0 ? 0.4 : -0.4))
            .animation(on ? jiggle.animation : Jiggle.settle, value: swung)
            .onChange(of: on, initial: true) { _, on in swung = on }
    }
}
