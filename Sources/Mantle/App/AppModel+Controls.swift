import AppKit
import CoreAudio
import MantleCore
import MantleSystem

extension AppModel {
    /// Called every second. Reads sound and brightness only while the panel is open (they
    /// can change from the keyboard), music every third second, and checks the timer.
    func tickControls() {
        // On a copy: a mutating call on a @Published value redraws everything, changed or not.
        var c = countdown
        if c.finished() { countdown = c; timerDone() }
        guard panelVisible else { return }
        refreshControls(full: false)
    }

    func refreshControls(full: Bool) {
        let layout = settings.activeHomeLayout
        if layout.contains(.sound) || full {
            let dev = AudioOutput.defaultDevice()
            set(\.output, dev)
            set(\.volume, AudioOutput.volume(of: dev).map { ($0 * 100).rounded() / 100 })
            set(\.muted, AudioOutput.isMuted(dev) ?? false)
            if full || !outputs.contains(where: { $0.id == dev }) { set(\.outputs, AudioOutput.outputDevices()) }
        }
        if layout.contains(.display) || full {
            set(\.brightness, DisplayBrightness.get().map { ($0 * 100).rounded() / 100 })
        }
        if layout.contains(.nowPlaying), full || Int(Date().timeIntervalSince1970) % 3 == 0 {
            nowPlaying.refresh()
        }
    }

    // MARK: Sound

    func setVolume(_ v: Double) {
        volume = v
        AudioOutput.setVolume(v, of: output)
        if v > 0 { muted = false }
    }

    func toggleMute() {
        muted.toggle()
        AudioOutput.setMuted(muted, output)
    }

    func selectOutput(_ d: AudioDevice) {
        guard AudioOutput.setDefaultDevice(d.id) else {
            return showToast("Couldn't switch to \(d.name)", warning: true)  // the sound controls are on home
        }
        output = d.id
        refreshControls(full: true)
        HUDController.shared.show(HUDMessage(title: "Sound output", detail: d.name, symbol: d.symbol))
    }

    // MARK: Display

    func setBrightness(_ v: Double) {
        brightness = v
        DisplayBrightness.set(v)
    }

    // MARK: Timer

    func startTimer(_ seconds: TimeInterval) {
        countdown.start(seconds)
        HUDController.shared.show(HUDMessage(title: "Timer started", detail: Format.countdown(seconds: seconds), symbol: "timer", page: .timer))
    }

    func pauseTimer() { countdown.pause() }
    func resumeTimer() { countdown.resume() }
    func addToTimer(_ s: TimeInterval) { countdown.add(s) }
    func cancelTimer() { countdown.cancel() }

    private func timerDone() {
        #if DEBUG
        let silent = ProcessInfo.processInfo.environment["MANTLE_DEBUG_HOOKS"] != nil
        #else
        let silent = false
        #endif
        if !silent { NSSound(named: "Glass")?.play() }
        HUDController.shared.show(HUDMessage(title: "Time's up", detail: "Your timer finished", symbol: "bell.fill", tint: .orange, page: .timer), for: 6)
    }
}
