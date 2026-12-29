import AppKit
import SwiftUI
import MantleCore
import MantleSystem

/// Hold a key and the trackpad's edges become sliders and buttons, and its middle a tool; let go and it's a normal
/// trackpad again. While the key isn't held nothing here runs: no timer, no touch reading.
@MainActor
final class TrackpadController: ObservableObject {
    static let shared = TrackpadController()

    /// What the map draws. Changes only while the key is held.
    @Published private(set) var settings = TrackpadSettings()
    /// The one in use: the front app's own, or the one for everything else.
    @Published private(set) var layout = PadLayout()
    /// Set while the layout belongs to the app in front.
    @Published private(set) var layoutApp: String?
    @Published private(set) var finger: CGPoint?
    @Published private(set) var sliding: PadEdge?
    @Published private(set) var levels: [PadSlide: Double] = [:]
    @Published private(set) var pressed: PadButton?
    @Published private(set) var mediaText: String?
    /// The tool that has the trackpad: a finger is on the middle, or its button was tapped.
    @Published private(set) var tool: PadTool?
    @Published private(set) var wheel: [WheelApp] = []
    @Published private(set) var picked: Int?
    /// Where the window will go, as a part of the screen.
    @Published private(set) var placing: CGRect?
    /// macOS changed or removed what this relies on: off until Mantle is opened again.
    @Published private(set) var problem: String?

    struct PadButton: Equatable { var edge: PadEdge; var index: Int }
    struct WheelApp: Identifiable, Equatable { let id: pid_t; let name: String; let icon: NSImage }

    private let keyTap = HoldKeyTap()
    private let touches = TrackpadTouches()
    private let freeze = PointerFreeze()
    private var gesture: PadGesture?
    private var pressedAt = 0.0
    private var keysAtPress: UInt32 = 0
    private var live = false
    private var watchdog: Timer?
    /// The level being changed, before it's rounded to what's shown.
    private var exact = 0.0
    private var levelAtStart = 0.0
    /// Movement not yet turned into a key press, for tabs and the timeline.
    private var stepped = 0.0
    /// The app that was in front when the key went down: shortcuts and windows go there.
    private var frontPID: pid_t?
    /// The tool came from a button, so it has the whole trackpad until it's been used.
    private var toolIsWholePad = false
    private var toolStart = CGPoint.zero
    private var toolLast = CGPoint.zero
    private var toolMoved = false
    private let clicks = PadHapticPlayer()
    /// Apps in the order they were last used, newest first. Kept only while this is on.
    private var recentApps: [pid_t] = []
    /// The song's position was read since the key went down (or since the last jump).
    private var mediaIsFresh = false
    /// A slide that began before its level was known: it joins in once the level arrives.
    private var waitingSlide: PadEdge?
    private var observers: [NSObjectProtocol] = []
    /// Checks only: fingers come from a script, and the real pointer is left alone.
    var simulating = false

    /// Longest a hold can last, so a stuck key can never keep the pointer frozen.
    static let longestHold = 60.0

    private init() {
        keyTap.onChange = { [weak self] down in down ? self?.keyDown() : self?.end(commit: true) }
    }

    var isHolding: Bool { gesture != nil }
    var isLive: Bool { live }
    var isListening: Bool { keyTap.isRunning }
    var isReading: Bool { touches.isRunning }

    /// Matches Settings. Safe to call often.
    func configure(_ s: TrackpadSettings, accessibility: Bool) {
        if s != settings { end(); settings = s }
        keyTap.key = s.holdKey
        if s.enabled && !TrackpadTouches.isAvailable && problem == nil { problem = Self.goneText }
        let run = s.enabled && accessibility && problem == nil
        if run, !keyTap.isRunning {
            keyTap.start()
            observe()
        } else if !run, keyTap.isRunning {
            keyTap.stop()
            end()
            recentApps = []
            observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
            observers = []
        }
    }

    private func observe() {
        if let front = NSWorkspace.shared.frontmostApplication { recentApps = [front.processIdentifier] }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier else { return }
            MainActor.assumeIsolated { () -> Void in
                guard let self else { return }
                self.recentApps = Array(([pid] + self.recentApps.filter { $0 != pid }).prefix(40))
            }
        })
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { () -> Void in self?.end() }
            })
        }
    }

    // MARK: Holding

    func keyDown() {
        guard gesture == nil, !PadPanelController.shared.isCapturing, simulating || (!PointerFreeze.buttonIsDown && !CleanModeController.shared.isActive) else { return }
        pressedAt = ProcessInfo.processInfo.systemUptime
        keysAtPress = HoldKeyTap.keyPressCount
        let front = NSWorkspace.shared.frontmostApplication
        frontPID = front?.processIdentifier
        layout = settings.layout(for: front?.bundleIdentifier)
        layoutApp = settings.appLayouts.contains { $0.bundleID == front?.bundleIdentifier } ? front?.localizedName : nil
        gesture = PadGesture(layout: layout, precision: settings.precision, startedAt: pressedAt)
        if settings.haptics.enabled { clicks.prepare() }
        if !simulating {
            guard touches.start(onFrames: { [weak self] in $0.forEach { self?.feed($0) } },
                                onProblem: { [weak self] in self?.fail($0) }) else { gesture = nil; return }
        }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.check() }
        }
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    /// Every 50 ms while the key is held.
    private func check() {
        let held = ProcessInfo.processInfo.systemUptime - pressedAt
        if !simulating {
            if !keyTap.isStillHeld { return end(commit: true) }
            // Another key: this is a shortcut like Fn-Delete, not a hold.
            guard HoldKeyTap.keyPressCount == keysAtPress, held < Self.longestHold else { return end() }
        }
        if !live, held >= settings.holdKey.delay { goLive() }
    }

    private func goLive() {
        guard simulating || freeze.start() else { return end() }
        live = true
        levels = [:]
        mediaIsFresh = false
        for edge in PadEdge.allCases where layout[edge].kind == .slide { readLevel(layout[edge].slide) }
        if PadEdge.allCases.contains(where: { layout[$0].kind == .slide && layout[$0].slide == .media }) {
            refreshMedia()
        }
        if settings.showMap { TrackpadMapWindow.shared.show() }
    }

    /// Anything read earlier may be about another song or position, so it isn't used meanwhile.
    private func refreshMedia() {
        mediaIsFresh = false
        AppModel.shared.nowPlaying.refresh { [weak self] in
            guard let self, self.live else { return }
            self.mediaIsFresh = true
            if self.activeSlide != .media { self.readLevel(.media) }
        }
    }

    /// `commit` finishes what the finger was doing, for the key being let go. Everything else
    /// that ends a hold (a shortcut, sleep, a stuck key) must not switch apps or move windows.
    func end(commit: Bool = false) {
        guard gesture != nil else { return }
        watchdog?.invalidate(); watchdog = nil
        touches.stop()
        freeze.stop()
        for e in gesture?.cancel(commit: commit) ?? [] { handle(e) }
        gesture = nil
        live = false
        finger = nil; sliding = nil; waitingSlide = nil; pressed = nil; mediaText = nil
        clearTool()
        TrackpadMapWindow.shared.hide()
    }

    private func fail(_ p: TrackpadTouches.Problem) {
        end()
        problem = Self.goneText
        keyTap.stop()
        AppModel.shared.showToast("Trackpad controls are off", detail: "This version of macOS changed how the trackpad works", warning: true, settings: "trackpad")
    }

    private static let goneText = "This version of macOS changed how apps read the trackpad, so trackpad controls are off until Mantle is updated."

    // MARK: Fingers

    func feed(_ contacts: [PadContact]) {
        guard gesture != nil else { return }
        let events = gesture?.feed(contacts, at: ProcessInfo.processInfo.systemUptime, live: live) ?? []
        if live, settings.showMap {
            let p = contacts.first.map { CGPoint(x: $0.x, y: $0.y) }
            // Skip moves too small to see.
            if (p == nil) != (finger == nil) || p.map({ abs($0.x - finger!.x) + abs($0.y - finger!.y) > 0.004 }) == true { finger = p }
        }
        events.forEach(handle)
    }

    private func handle(_ e: PadGesture.Event) {
        switch e {
        case .slideBegan(let edge):
            let slide = layout[edge].slide
            if slide.stepSize != nil { sliding = edge; stepped = 0; return click(settings.haptics.enabled) }
            readLevel(slide)
            waitingSlide = edge
            if levels[slide] == nil { click(settings.haptics.enabled) } else { beginSlide(edge) }
        case .slideMoved(let edge, let moved):
            if waitingSlide == edge { beginSlide(edge) }
            guard sliding == edge else { return }
            move(layout[edge].slide, by: moved)
        case .slideEnded(let edge):
            waitingSlide = nil
            guard sliding == edge else { return }
            finish(layout[edge].slide)
            sliding = nil
        case .tapped(let edge, let i):
            let action = layout[edge].buttons[i]
            guard action != .none else { return }
            let b = PadButton(edge: edge, index: i)
            pressed = b
            click(settings.haptics.onButtons)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                MainActor.assumeIsolated { () -> Void in if self?.pressed == b { self?.pressed = nil } }
            }
            if case .key(let k) = action {
                if let frontPID { PadKeySender.send(k, to: frontPID) }
            } else { AppModel.shared.runPad(action) }
        case .toolBegan(let x, let y): beginTool(x, y)
        case .toolMoved(let x, let y): moveTool(x, y)
        case .toolEnded(let x, let y): moveTool(x, y); finishTool()
        }
    }

    private var activeSlide: PadSlide? { tool == .timer ? .timer : sliding.map { layout[$0].slide } }

    private func beginSlide(_ edge: PadEdge) {
        guard let now = levels[layout[edge].slide] else { return }
        waitingSlide = nil
        sliding = edge
        exact = now
        levelAtStart = now
    }

    private func move(_ slide: PadSlide, by moved: Double) {
        if let size = slide.stepSize {
            stepped += moved
            // A quick swipe can't flood the app with keys.
            for _ in 0..<4 where abs(stepped) >= size {
                let right = stepped > 0
                stepped -= right ? size : -size
                guard let frontPID else { return }
                if slide == .tabs { PadKeySender.send(right ? .nextTab : .previousTab, to: frontPID) } else { PadKeySender.arrow(right: right, to: frontPID) }
                click(settings.haptics.enabled)
            }
            if abs(stepped) >= size { stepped = 0 }
            return
        }
        guard let old = levels[slide] else { return }
        exact = min(max(exact + moved * 1.2, 0), 1)
        let v: Double
        if slide == .timer {
            let steps = Double(settings.timerMax / settings.timerStep)
            v = (exact * steps).rounded() / steps
        } else { v = (exact * 100).rounded() / 100 }
        guard v != old else { return }
        levels[slide] = v
        apply(slide, v, done: false)
        if slide == .timer || settings.haptics.clicks(from: old, to: v) { click(settings.haptics.enabled) }
    }

    private func finish(_ slide: PadSlide) {
        if slide.stepSize == nil, let v = levels[slide], v != levelAtStart { apply(slide, v, done: true) }
    }

    private func click(_ on: Bool) {
        if settings.haptics.enabled, on { clicks.play(settings.haptics.strength) }
    }

    /// Settings' "Try It": a few clicks in a row.
    func tryClicks() {
        clicks.prepare()
        let strength = settings.haptics.strength
        for i in 0..<5 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 + Double(i) * 0.22) { [clicks] in clicks.play(strength) }
        }
    }

    // MARK: Tools

    /// A button gave a tool the whole trackpad.
    func use(_ t: PadTool) {
        guard live else { return }
        switch t {
        case .sketch, .scale:
            DispatchQueue.main.async { MainActor.assumeIsolated { () -> Void in self.end(); PadPanelController.shared.open(t) } }
        case .appWheel, .windowPlacer, .timer:
            tool = t
            toolIsWholePad = true
            gesture?.wholePad = true
            prepareTool(t)
        }
    }

    private func prepareTool(_ t: PadTool) {
        if t == .appWheel { loadWheel() }
        if t == .timer { readLevel(.timer); exact = levels[.timer] ?? 0; levelAtStart = exact }
        TrackpadMapWindow.shared.show()
    }

    private func beginTool(_ x: Double, _ y: Double) {
        if tool == nil {
            guard let t = layout.middle.tool else { return }
            tool = t
            prepareTool(t)
        }
        toolStart = CGPoint(x: x, y: y); toolLast = toolStart; toolMoved = false
        click(settings.haptics.onTools)
    }

    private func moveTool(_ x: Double, _ y: Double) {
        let p = CGPoint(x: x, y: y)
        if hypot(x - toolStart.x, y - toolStart.y) > 0.03 { toolMoved = true }
        switch tool {
        case .appWheel:
            let i = AppWheel.pick(dx: (x - toolStart.x) * PadGesture.aspect, dy: y - toolStart.y, count: wheel.count, current: picked)
            if i != picked { picked = i; if i != nil { click(settings.haptics.onTools) } }
        case .windowPlacer:
            guard toolMoved else { return }
            let part = settings.grid.rect(from: spot(toolStart), to: spot(p))
            if part != placing {
                if settings.grid != .free { click(settings.haptics.onTools) }
                placing = part
            }
        case .timer: move(.timer, by: x - toolLast.x)
        default: break
        }
        toolLast = p
    }

    /// From the middle, the middle stands for the whole screen.
    private func spot(_ p: CGPoint) -> CGPoint {
        if toolIsWholePad { return p }
        let m = PadGesture.middle(x: p.x, y: p.y)
        return CGPoint(x: m.x, y: m.y)
    }

    private func finishTool() {
        let model = AppModel.shared
        switch tool {
        case .appWheel:
            let app = picked.flatMap { wheel.indices.contains($0) ? wheel[$0] : nil }
            clearTool()
            guard let app else { break }
            // Done with the trackpad: the next thing is using that app.
            DispatchQueue.main.async { MainActor.assumeIsolated { () -> Void in self.end(); Self.bringForward(app.id) } }
        case .windowPlacer:
            if let placing { model.placeWindow(placing, pid: frontPID) }
            clearTool()
        case .timer:
            finish(.timer)
            clearTool()
        default: clearTool()
        }
        if live, !settings.showMap { TrackpadMapWindow.shared.hide() }
    }

    private func clearTool() {
        tool = nil; wheel = []; picked = nil; placing = nil
        toolIsWholePad = false
        gesture?.wholePad = false
    }

    private func loadWheel() {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        let byID = Dictionary(running.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        let order = AppWheel.order(running.map { (id: $0.processIdentifier, name: $0.localizedName ?? "") }, recent: recentApps,
                                   front: frontPID, byName: settings.wheelByName, limit: settings.wheelSize)
        wheel = order.compactMap { id in
            byID[id].map { WheelApp(id: id, name: $0.localizedName ?? "App", icon: $0.icon ?? NSImage(named: NSImage.applicationIconName)!) }
        }
    }

    /// Like a click on its Dock icon: also brings back an app with no open window.
    private static func bringForward(_ pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        guard let url = app.bundleURL else { app.activate(); return }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = true
        c.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: c) { _, _ in }
    }

    // MARK: Sliders

    private func readLevel(_ s: PadSlide) {
        let model = AppModel.shared
        switch s {
        case .volume:
            model.set(\.output, AudioOutput.defaultDevice())
            levels[s] = AudioOutput.isMuted() == true ? 0 : AudioOutput.volume()
        case .brightness: levels[s] = DisplayBrightness.get()
        case .fans: levels[s] = model.fanLevel
        case .timer:
            let left = model.countdown.remaining() ?? 0
            let steps = Double(settings.timerMax / settings.timerStep)
            levels[s] = min((left / 60 / Double(settings.timerStep)).rounded() / steps, 1)
        case .tabs, .timeline: break
        case .media:
            guard mediaIsFresh, let i = model.nowPlaying.info, i.duration > 0 else {
                levels[s] = nil; mediaText = nil
                return
            }
            let at = i.position + (i.isPlaying ? Date().timeIntervalSince(i.readAt) : 0)
            levels[s] = min(max(at / i.duration, 0), 1)
            mediaText = Self.clock(at) + " / " + Self.clock(i.duration)
        }
    }

    private func apply(_ s: PadSlide, _ v: Double, done: Bool) {
        let model = AppModel.shared
        switch s {
        case .volume: if !done { model.setVolume(v) }
        case .brightness: if !done { model.setBrightness(v) }
        // Fans take seconds to follow, so they're only told where the slide ended.
        case .fans: if done { model.setFanLevel(v) }
        case .timer:
            guard done else { return }
            if v > 0 { model.startTimer((v * Double(settings.timerMax)).rounded() * 60) } else { model.stopTimerFromPad() }
        case .tabs, .timeline: break
        case .media:
            guard let i = model.nowPlaying.info else { return }
            mediaText = Self.clock(v * i.duration) + " / " + Self.clock(i.duration)
            // Players stutter when asked to jump a hundred times a second: jump once, at the end.
            if done { model.nowPlaying.seek(to: v * i.duration); refreshMedia() }
        }
    }

    /// The words for the slide being used, or nil for one that only sends keys.
    func levelText(_ s: PadSlide) -> String? {
        guard let v = levels[s] else { return nil }
        switch s {
        case .media: return mediaText ?? ""
        case .timer: return v == 0 ? "No timer" : "\(Int((v * Double(settings.timerMax)).rounded())) min"
        case .fans: return v == 0 ? "Automatic" : "\(Int((v * 100).rounded()))%"
        case .tabs, .timeline: return nil
        case .volume, .brightness: return "\(Int((v * 100).rounded()))%"
        }
    }

    static func clock(_ s: Double) -> String {
        let n = Int(max(0, s.isFinite ? s : 0))
        return "\(n / 60):" + String(format: "%02d", n % 60)
    }
}

extension AppModel {
    /// Runs a trackpad button. Every action is one Mantle already has, or an app the person chose.
    func runPad(_ a: PadTap) {
        switch a {
        case .none: break
        case .app(let id):
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
                return showToast("That app isn't on this Mac any more", warning: true, settings: "trackpad")
            }
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, _ in }
        case .playPause: nowPlaying.send(.playPause)
        case .nextTrack: nowPlaying.send(.next)
        case .previousTrack: nowPlaying.send(.previous)
        case .mute:
            set(\.output, AudioOutput.defaultDevice())
            set(\.muted, AudioOutput.isMuted(output) ?? false)
            toggleMute()
            showToast(muted ? "Sound muted" : "Sound on", symbol: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        case .screenshot: endPadThen { self.capture(.screenshot) }
        case .copyText: endPadThen { self.capture(.text) }
        case .pickColor: endPadThen { self.pickColor() }
        case .keepAwake: keepAwakeActive ? stopKeepAwake() : startKeepAwake(.indefinite)
        case .darkMode: run(.toggleDarkMode)
        case .lockScreen: endPadThen { self.run(.lockScreen) }
        case .sleepDisplay: run(.sleepDisplay)
        case .tool(let t): TrackpadController.shared.use(t)
        case .key: break // sent by the controller, which knows the app
        case .mantle: endPadThen { NotchController.shared.open(pinned: true) }
        case .commandBar: endPadThen { CommandBarController.shared.toggle() }
        case .clipboard: endPadThen { ClipboardPanelController.shared.toggle() }
        }
    }

    /// These need the pointer or the keyboard, so give the trackpad back first.
    private func endPadThen(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { TrackpadController.shared.end(); work() } }
    }

    func placeWindow(_ part: CGRect, pid: pid_t?) {
        do { try windows.place(part, pid: pid) } catch { showToast(String(describing: error), page: .windows) }
    }

    /// 0 is "macOS decides". nil when this Mac's fans can't be set.
    var fanLevel: Double? {
        guard settings.enabledFeatures.contains(.fans), fanHardware != .none, fanHelperVersion != nil else { return nil }
        switch settings.fanMode {
        case .automatic: return 0
        case .fixed(let p): return min(max(p / 100, 0), 1)
        default: return fans.isEmpty ? 0 : fans.map(\.fraction).reduce(0, +) / Double(fans.count)
        }
    }

    func setFanLevel(_ v: Double) {
        var s = settings
        s.fanMode = v <= 0 ? .automatic : .fixed(percent: (v * 100).rounded())
        s.fanModeUntil = v <= 0 ? nil : s.fanModeDuration.endDate(from: Date())
        settings = s
    }

    func stopTimerFromPad() {
        guard countdown.isActive else { return }
        cancelTimer()
        HUDController.shared.show(HUDMessage(title: "Timer stopped", symbol: "timer", page: .timer))
    }

    func configureTrackpad() {
        TrackpadController.shared.configure(settings.trackpad, accessibility: accessibilityGranted)
    }
}
