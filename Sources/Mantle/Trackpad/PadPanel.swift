import AppKit
import SwiftUI
import MantleCore
import MantleSystem

/// The sketch pad and the scale. They have the trackpad to themselves while their window is
/// in front, with no key to hold. Clicking elsewhere, sleep, or two quiet minutes gives it back.
@MainActor
final class PadPanelController: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = PadPanelController()

    @Published private(set) var tool: PadTool?
    @Published private(set) var ink = PadInk()
    @Published private(set) var scale = PadScale()
    /// The trackpad draws or weighs right now, and the pointer is held still.
    @Published private(set) var isCapturing = false
    @Published private(set) var problem: String?

    private var window: PadPanelWindow?
    private let touches = TrackpadTouches()
    private let freeze = PointerFreeze()
    private var finger: Int32?
    /// Fingers already down when it opened, until they lift.
    private var ignored: Set<Int32>?
    private var watchdog: Timer?
    private var lastUse = 0.0
    private var capturedAt = 0.0
    private var lastScaleDraw = 0.0
    private var observers: [NSObjectProtocol] = []
    /// Checks only: fingers come from a script, and the real pointer is left alone.
    var simulating = false

    static let quietLimit = 120.0

    func open(_ t: PadTool) {
        guard t == .sketch || t == .scale else { return }
        close()
        problem = nil
        let w = PadPanelWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        w.title = t == .sketch ? "Mantle Sketch" : "Mantle Scale"
        w.appearance = AppModel.shared.theme.colorScheme.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
        w.delegate = self
        w.onKey = { [weak self] in self?.key($0) ?? false }
        tool = t
        let host = NSHostingView(rootView: PadPanelView(panel: self).environmentObject(AppModel.shared))
        w.contentView = host
        w.setContentSize(host.fittingSize)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let f = screen?.visibleFrame { w.setFrameOrigin(CGPoint(x: f.midX - w.frame.width / 2, y: f.midY - w.frame.height / 2)) }
        window = w
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { () -> Void in self?.pause() }
            })
        }
        w.makeKeyAndOrderFront(nil)
        capture()
    }

    func close() {
        guard tool != nil else { return }
        pause()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        window?.delegate = nil
        window?.orderOut(nil)
        window = nil
        tool = nil
        // A signature isn't kept anywhere once the window is gone.
        ink = PadInk(); scale = PadScale()
    }

    func windowDidBecomeKey(_ notification: Notification) { capture() }
    func windowDidResignKey(_ notification: Notification) { pause() }

    // MARK: The trackpad

    func capture() {
        guard tool != nil, !isCapturing else { return }
        TrackpadController.shared.end()
        ignored = nil; finger = nil
        if !simulating {
            guard AppModel.shared.accessibilityGranted else { problem = "Allow Mantle in Accessibility first, so it can hold the pointer still."; return }
            guard TrackpadTouches.isAvailable else { problem = "This version of macOS changed how apps read the trackpad."; return }
            guard freeze.start() else { problem = "Mantle couldn't hold the pointer still."; return }
            guard touches.start(onFrames: { [weak self] in $0.forEach { self?.feed($0) } },
                                onProblem: { [weak self] _ in self?.pause(); self?.problem = "This version of macOS changed how apps read the trackpad." }) else {
                freeze.stop()
                problem = problem ?? "No trackpad found."
                return
            }
        }
        problem = nil
        isCapturing = true
        lastUse = ProcessInfo.processInfo.systemUptime
        capturedAt = lastUse
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in
                guard let self else { return }
                if ProcessInfo.processInfo.systemUptime - self.lastUse > Self.quietLimit { self.pause() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    func pause() {
        watchdog?.invalidate(); watchdog = nil
        touches.stop()
        freeze.stop()
        ink.lift()
        if isCapturing { isCapturing = false }
        if scale != PadScale() { scale = PadScale() }
    }

    func feed(_ contacts: [PadContact]) {
        guard isCapturing else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !contacts.isEmpty { lastUse = now }
        if tool == .scale {
            var s = scale
            // Whatever rests on it adds up, fingers included.
            s.feed(contacts.isEmpty ? nil : contacts.reduce(0) { $0 + $1.force }, at: now)
            weighing = s
            if s.status != scale.status || now - lastScaleDraw > 0.1 { scale = s; lastScaleDraw = now }
            return
        }
        let ids = Set(contacts.map(\.id))
        // Resting fingers report at once; one first heard of later is there to draw.
        if ignored == nil { ignored = now - capturedAt > PadGesture.restingWindow ? [] : ids }
        ignored?.formIntersection(ids)
        if let f = finger, let c = contacts.first(where: { $0.id == f }) {
            ink.add(CGPoint(x: c.x, y: c.y))
            return
        }
        if finger != nil { finger = nil; ink.lift() }
        // The first finger draws; a palm or a second one that lands meanwhile doesn't.
        if let c = contacts.first(where: { !ignored!.contains($0.id) }) {
            finger = c.id
            ignored?.formUnion(ids.subtracting([c.id]))
            ink.add(CGPoint(x: c.x, y: c.y))
        }
    }
    /// Every reading; `scale` is what's drawn, ten times a second.
    private var weighing: PadScale {
        get { latest ?? scale }
        set { latest = newValue; if newValue.status == .noTouch { latest = nil } }
    }
    private var latest: PadScale?

    // MARK: Keys and buttons

    private func key(_ e: NSEvent) -> Bool {
        lastUse = ProcessInfo.processInfo.systemUptime
        let command = e.modifierFlags.contains(.command)
        switch (tool, e.keyCode) {
        case (_, 53): close()                                   // Esc
        case (.sketch, 36), (.sketch, 76): copySketch()         // Return, Enter
        case (.sketch, 51), (.sketch, 117): clearInk()          // Delete
        case (.sketch, _) where command && e.charactersIgnoringModifiers == "z": undoInk()
        case (.sketch, _) where command && e.charactersIgnoringModifiers == "c": copySketch()
        case (.scale, 49): zeroScale()                          // Space
        case (.scale, _) where !command && e.charactersIgnoringModifiers?.lowercased() == "s": setScale()
        case (_, _) where command && e.charactersIgnoringModifiers == "w": close()
        default: return false
        }
        return true
    }

    func undoInk() { ink.undo() }
    func clearInk() { ink.clear() }

    func zeroScale() { var s = weighing; s.zero(); latest = s; scale = s }

    /// The thing on the trackpad weighs what Settings says it does.
    func setScale() {
        let model = AppModel.shared
        if let k = weighing.calibration(knownGrams: model.settings.trackpad.scaleKnownGrams) {
            model.settings.trackpad.scaleGramsPerUnit = k
        } else { NSSound.beep() }
    }

    func copySketch() {
        guard !ink.isEmpty, let art = SketchArt.make(ink, settings: AppModel.shared.settings.trackpad) else { NSSound.beep(); return }
        // Checks leave the person's clipboard alone.
        let pb = simulating ? NSPasteboard(name: .init("app.mantle.sketch-check")) : NSPasteboard.general
        // A signature stays on this Mac and out of clipboard histories, Mantle's included.
        pb.prepareForNewContents(with: .currentHostOnly)
        let item = NSPasteboardItem()
        item.setData(art.png, forType: .png)
        item.setData(art.pdf, forType: .pdf)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        pb.writeObjects([item])
        close()
        HUDController.shared.show(HUDMessage(title: "Sketch copied", detail: "Paste it into your document", symbol: "signature"))
    }
}

private final class PadPanelWindow: NSPanel {
    var onKey: (NSEvent) -> Bool = { _ in false }
    override var canBecomeKey: Bool { true }
    override func keyDown(with e: NSEvent) { if !onKey(e) { super.keyDown(with: e) } }
    override func performKeyEquivalent(with e: NSEvent) -> Bool { onKey(e) || super.performKeyEquivalent(with: e) }
}

/// The drawing on its own, cropped, with nothing behind it.
enum SketchArt {
    static func make(_ ink: PadInk, settings: TrackpadSettings) -> (png: Data, pdf: Data, size: CGSize)? {
        let path = ink.path(in: PadPanelController.canvasSize, flipped: false)
        let pad = settings.inkWidth / 2 + 3
        let box = path.boundingBox.insetBy(dx: -pad, dy: -pad).integral
        guard !ink.isEmpty, box.width.isFinite, box.width > 0, box.height > 0 else { return nil }
        func draw(_ c: CGContext) {
            c.translateBy(x: -box.minX, y: -box.minY)
            c.addPath(path)
            c.setStrokeColor(settings.inkColor.cgColor)
            c.setLineWidth(settings.inkWidth)
            c.setLineCap(.round); c.setLineJoin(.round)
            c.strokePath()
        }
        let scale: CGFloat = 4
        guard let bitmap = CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        bitmap.scaleBy(x: scale, y: scale)
        draw(bitmap)
        guard let image = bitmap.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = box.size
        let pdf = NSMutableData()
        var page = CGRect(origin: .zero, size: box.size)
        guard let png = rep.representation(using: .png, properties: [:]), let consumer = CGDataConsumer(data: pdf),
              let c = CGContext(consumer: consumer, mediaBox: &page, nil) else { return nil }
        c.beginPDFPage(nil); draw(c); c.endPDFPage(); c.closePDF()
        return (png, pdf as Data, box.size)
    }
}

extension PadPanelController { nonisolated static var canvasSize: CGSize { CGSize(width: 560, height: 350) } }

extension PadInkColor {
    var title: String { rawValue.capitalized }
    var cgColor: CGColor {
        switch self {
        case .black: return CGColor(srgbRed: 0.05, green: 0.05, blue: 0.07, alpha: 1)
        case .blue: return CGColor(srgbRed: 0.07, green: 0.2, blue: 0.6, alpha: 1)
        case .red: return CGColor(srgbRed: 0.75, green: 0.1, blue: 0.1, alpha: 1)
        }
    }
}

struct PadPanelView: View {
    @ObservedObject var panel: PadPanelController
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            if panel.tool == .scale { scale } else { sketch }
            if let p = panel.problem {
                Text(p).font(.system(size: 12, weight: .medium)).foregroundStyle(.red)
            } else if !panel.isCapturing {
                Text("Paused, so the pointer works again. Click here to go on.").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .mantleGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { panel.capture() }
        .padding(24)
    }

    private func hint(_ key: String, _ what: String) -> some View {
        HStack(spacing: 5) {
            Text(key).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 7).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.primary.opacity(0.12)))
            Text(what).font(.system(size: 12))
        }
    }

    /// For the mouse, while paused. During drawing the pointer is held still, so keys do it.
    private func action(_ key: String, _ what: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { hint(key, what) }.buttonStyle(.plain)
    }

    private var sketch: some View {
        let t = model.settings.trackpad
        return VStack(spacing: 14) {
            // Paper, in light and dark: that's where it will end up.
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white)
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.black.opacity(0.14), lineWidth: 1))
                if panel.ink.isEmpty {
                    Text("Sign or draw with one finger").font(.system(size: 15)).foregroundStyle(.black.opacity(0.35))
                }
                Canvas { c, size in
                    c.stroke(Path(panel.ink.path(in: size, flipped: true)), with: .color(Color(cgColor: t.inkColor.cgColor)),
                             style: StrokeStyle(lineWidth: t.inkWidth, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: PadPanelController.canvasSize.width, height: PadPanelController.canvasSize.height)
            HStack(spacing: 18) {
                action("return", "Copy") { panel.copySketch() }
                action("⌘Z", "Undo") { panel.undoInk() }
                action("delete", "Clear") { panel.clearInk() }
                action("esc", "Close") { panel.close() }
            }
        }
    }

    private var scale: some View {
        let t = model.settings.trackpad, s = panel.scale
        let grams = s.grams(t.scaleGramsPerUnit)
        return VStack(spacing: 12) {
            Image(systemName: "scalemass").font(.system(size: 24, weight: .medium))
            Text(grams.map { "≈ \(Int($0.rounded())) g" } ?? (t.scaleGramsPerUnit == nil && s.status != .noTouch ? "Not set up yet" : "–"))
                .font(.system(size: 44, weight: .semibold)).monospacedDigit()
                .opacity(s.status == .steady || grams == nil ? 1 : 0.55)
            Text(message(s, isSet: t.scaleGramsPerUnit != nil)).font(.system(size: 13)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(width: 400, height: 54, alignment: .top)
            HStack(spacing: 18) {
                action("space", "Zero") { panel.zeroScale() }
                action("S", "This weighs \(Int(t.scaleKnownGrams)) g") { panel.setScale() }
                action("esc", "Close") { panel.close() }
            }
        }
        .frame(width: 440)
        .padding(.vertical, 8)
    }

    private func message(_ s: PadScale, isSet: Bool) -> String {
        switch s.status {
        case .noTouch: return "Rest one finger lightly on the trackpad and keep it there. It only measures while it feels a finger."
        case .climbing: return "This trackpad's reading keeps climbing instead of settling, so it can't be used as a scale."
        case .settling: return "Hold still…"
        case .steady where s.load < 1: return "Press Space for zero, then put the object beside your finger."
        case .steady: return isSet ? "A rough weight. Keep your finger just as light as when you pressed Space."
            : "To set it up, put something you know the weight of on it, then press S. Its weight is in Settings > Trackpad."
        }
    }
}
