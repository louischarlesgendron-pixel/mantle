import AppKit
import SwiftUI
import MantleCore
import MantleSystem

/// Hold a key and the trackpad's edges become sliders and buttons; let go and it's a normal
/// trackpad again. While the key isn't held nothing here runs: no timer, no touch reading.
@MainActor
final class TrackpadController: ObservableObject {
    static let shared = TrackpadController()

    /// What the map draws. Changes only while the key is held.
    @Published private(set) var settings = TrackpadSettings()
    @Published private(set) var finger: CGPoint?
    @Published private(set) var sliding: PadEdge?
    @Published private(set) var levels: [PadSlide: Double] = [:]
    @Published private(set) var pressed: PadButton?
    @Published private(set) var mediaText: String?
    /// macOS changed or removed what this relies on: off until Mantle is opened again.
    @Published private(set) var problem: String?

    struct PadButton: Equatable { var edge: PadEdge; var index: Int }

    private let keyTap = HoldKeyTap()
    private let touches = TrackpadTouches()
    private let freeze = PointerFreeze()
    private var gesture: PadGesture?
    private var pressedAt = 0.0
    private var keysAtPress: UInt32 = 0
    private var live = false
    private var watchdog: Timer?
    private var startLevel = 0.0
    /// The song's position was read since the key went down (or since the last jump).
    private var mediaIsFresh = false
    /// A slide that began before its level was known: it joins in once the level arrives.
    private var waitingSlide: PadEdge?
    private var lastTick = 0
    private var observers: [NSObjectProtocol] = []
    /// Checks only: fingers come from a script, and the real pointer is left alone.
    var simulating = false

    /// Longest a hold can last, so a stuck key can never keep the pointer frozen.
    static let longestHold = 60.0

    private init() {
        keyTap.onChange = { [weak self] down in down ? self?.keyDown() : self?.end() }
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
            observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
            observers = []
        }
    }

    private func observe() {
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { () -> Void in self?.end() }
            })
        }
    }

    // MARK: Holding

    func keyDown() {
        guard gesture == nil, simulating || (!PointerFreeze.buttonIsDown && !CleanModeController.shared.isActive) else { return }
        pressedAt = ProcessInfo.processInfo.systemUptime
        keysAtPress = HoldKeyTap.keyPressCount
        gesture = PadGesture(settings: settings)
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
            // Another key: this is a shortcut like Fn-Delete, not a hold.
            guard keyTap.isStillHeld, HoldKeyTap.keyPressCount == keysAtPress, held < Self.longestHold else { return end() }
        }
        if !live, held >= settings.holdKey.delay { goLive() }
    }

    private func goLive() {
        guard simulating || freeze.start() else { return end() }
        live = true
        levels = [:]
        mediaIsFresh = false
        for edge in PadEdge.allCases where settings[edge].kind == .slide { readLevel(settings[edge].slide) }
        if PadEdge.allCases.contains(where: { settings[$0].kind == .slide && settings[$0].slide == .media }) {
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
            if self.sliding.map({ self.settings[$0].slide }) != .media { self.readLevel(.media) }
        }
    }

    func end() {
        guard gesture != nil else { return }
        watchdog?.invalidate(); watchdog = nil
        touches.stop()
        freeze.stop()
        for e in gesture?.cancel() ?? [] { handle(e) }
        gesture = nil
        live = false
        finger = nil; sliding = nil; waitingSlide = nil; pressed = nil; mediaText = nil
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
            let slide = settings[edge].slide
            readLevel(slide)
            waitingSlide = edge
            if levels[slide] == nil { tick() } else { beginSlide(edge) }
        case .slideMoved(let edge, let moved):
            if waitingSlide == edge { beginSlide(edge) }
            guard sliding == edge else { return }
            let slide = settings[edge].slide
            let v = (min(max(startLevel + moved * 1.2, 0), 1) * 100).rounded() / 100
            guard v != levels[slide] else { return }
            levels[slide] = v
            apply(slide, v, done: false)
            let step = Int((v * 10).rounded())
            if step != lastTick { lastTick = step; tick() }
        case .slideEnded(let edge):
            waitingSlide = nil
            guard sliding == edge else { return }
            let slide = settings[edge].slide
            if let v = levels[slide] { apply(slide, v, done: true) }
            sliding = nil
        case .tapped(let edge, let i):
            let action = settings[edge].buttons[i]
            guard action != .none else { return }
            let b = PadButton(edge: edge, index: i)
            pressed = b
            tick()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                MainActor.assumeIsolated { () -> Void in if self?.pressed == b { self?.pressed = nil } }
            }
            AppModel.shared.runPad(action)
        }
    }

    private func beginSlide(_ edge: PadEdge) {
        guard let now = levels[settings[edge].slide] else { return }
        waitingSlide = nil
        sliding = edge
        startLevel = now
        lastTick = Int((now * 10).rounded())
    }

    private func tick() {
        if settings.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    }

    // MARK: Sliders

    private func readLevel(_ s: PadSlide) {
        let model = AppModel.shared
        switch s {
        case .volume:
            model.set(\.output, AudioOutput.defaultDevice())
            levels[s] = AudioOutput.isMuted() == true ? 0 : AudioOutput.volume()
        case .brightness: levels[s] = DisplayBrightness.get()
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
        case .media:
            guard let i = model.nowPlaying.info else { return }
            mediaText = Self.clock(v * i.duration) + " / " + Self.clock(i.duration)
            // Players stutter when asked to jump a hundred times a second: jump once, at the end.
            if done { model.nowPlaying.seek(to: v * i.duration); refreshMedia() }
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
        case .mantle: endPadThen { NotchController.shared.open(pinned: true) }
        case .commandBar: endPadThen { CommandBarController.shared.toggle() }
        case .clipboard: endPadThen { ClipboardPanelController.shared.toggle() }
        }
    }

    /// These need the pointer or the keyboard, so give the trackpad back first.
    private func endPadThen(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { TrackpadController.shared.end(); work() } }
    }

    func configureTrackpad() {
        TrackpadController.shared.configure(settings.trackpad, accessibility: accessibilityGranted)
    }
}
