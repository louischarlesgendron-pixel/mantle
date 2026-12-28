import Foundation
import os
import MantleCore

/// Where fingers are on the trackpad, from the private service macOS's own gestures use
/// (there is no public one for other apps' windows). Loaded at run time: if a macOS update
/// removes it, the feature is unavailable and nothing else changes.
///
/// Reads only between `start` and `stop`, which Mantle calls while the chosen key is held.
/// Frames are handed over and forgotten: never stored, logged or sent anywhere.
@MainActor
public final class TrackpadTouches {
    public enum Problem: Sendable { case unavailable, layoutChanged }

    private typealias Device = UnsafeMutableRawPointer
    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?, Int32, Double, Int32) -> Int32
    private struct API {
        var list: @convention(c) () -> Unmanaged<CFArray>?
        var register: @convention(c) (Device, Callback) -> Void
        var unregister: @convention(c) (Device, Callback) -> Void
        var start: @convention(c) (Device, Int32) -> Int32
        var stop: @convention(c) (Device) -> Int32
        var size: @convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32
    }

    private static let api: API? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY),
              let list = dlsym(h, "MTDeviceCreateList"), let reg = dlsym(h, "MTRegisterContactFrameCallback"),
              let unreg = dlsym(h, "MTUnregisterContactFrameCallback"), let start = dlsym(h, "MTDeviceStart"),
              let stop = dlsym(h, "MTDeviceStop"), let size = dlsym(h, "MTDeviceGetSensorSurfaceDimensions") else { return nil }
        return API(list: unsafeBitCast(list, to: (@convention(c) () -> Unmanaged<CFArray>?).self),
                   register: unsafeBitCast(reg, to: (@convention(c) (Device, Callback) -> Void).self),
                   unregister: unsafeBitCast(unreg, to: (@convention(c) (Device, Callback) -> Void).self),
                   start: unsafeBitCast(start, to: (@convention(c) (Device, Int32) -> Int32).self),
                   stop: unsafeBitCast(stop, to: (@convention(c) (Device) -> Int32).self),
                   size: unsafeBitCast(size, to: (@convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32).self))
    }()

    public static var isAvailable: Bool { api != nil }

    /// Holds the devices for as long as they run (the array owns them).
    private var devices: CFArray?
    private var running: [Device] = []

    public init() {}
    public var isRunning: Bool { !running.isEmpty }

    /// `onFrames` gets every frame in order, on the main thread. Returns false without a trackpad.
    public func start(onFrames: @escaping @MainActor ([[PadContact]]) -> Void,
                      onProblem: @escaping @MainActor (Problem) -> Void) -> Bool {
        guard let api = Self.api else { onProblem(.unavailable); return false }
        guard !isRunning else { return true }
        // Asked for each time, so a Magic Trackpad connected later just works.
        guard let list = api.list()?.takeRetainedValue() else { return false }
        let pads = (0..<CFArrayGetCount(list)).compactMap { i -> Device? in
            guard let d = CFArrayGetValueAtIndex(list, i).map({ UnsafeMutableRawPointer(mutating: $0) }) else { return nil }
            var w: Int32 = 0, h: Int32 = 0
            // A Magic Mouse is a touch surface too, but taller than wide.
            return api.size(d, &w, &h) == 0 && w > h ? d : nil
        }
        guard !pads.isEmpty else { return false }
        TouchInbox.open(onFrames: onFrames, onProblem: { onProblem(.layoutChanged) })
        devices = list
        for d in pads {
            api.register(d, touchCallback)
            _ = api.start(d, 0)
        }
        running = pads
        return true
    }

    public func stop() {
        TouchInbox.close()
        guard let api = Self.api else { return }
        for d in running {
            api.unregister(d, touchCallback)
            _ = api.stop(d)
        }
        running = []
        devices = nil
    }
}

/// Carries frames from the trackpad's thread to the main one. The callback has no room for a
/// context pointer, so there is one inbox.
private enum TouchInbox {
    struct State {
        var session = 0
        var isOpen = false
        var frames: [[PadContact]] = []
        var scheduled = false
        var device: UInt = 0
        var bad = 0
    }
    static let state = OSAllocatedUnfairLock(initialState: State())
    @MainActor static var onFrames: (@MainActor ([[PadContact]]) -> Void)?
    @MainActor static var onProblem: (@MainActor () -> Void)?

    @MainActor static func open(onFrames f: @escaping @MainActor ([[PadContact]]) -> Void, onProblem p: @escaping @MainActor () -> Void) {
        onFrames = f; onProblem = p
        state.withLock { let next = $0.session + 1; $0 = State(); $0.session = next; $0.isOpen = true }
    }

    @MainActor static func close() {
        onFrames = nil; onProblem = nil
        state.withLock { let s = $0.session; $0 = State(); $0.session = s }
    }

    static func receive(device: UInt, _ contacts: [PadContact]?) {
        enum Next { case nothing, drain(Int), problem(Int) }
        let next: Next = state.withLock { s in
            guard s.isOpen else { return .nothing }
            guard let contacts else {
                s.bad += 1
                // One odd frame could be a hiccup; three in a row is a different layout.
                if s.bad == 3 { s.isOpen = false; return .problem(s.session) }
                return .nothing
            }
            s.bad = 0
            // With two trackpads, follow the one being touched until it's clear.
            if s.device == 0 || s.device == device { s.device = contacts.isEmpty ? 0 : device } else { return .nothing }
            s.frames.append(contacts)
            if s.scheduled { return .nothing }
            s.scheduled = true
            return .drain(s.session)
        }
        switch next {
        case .nothing: break
        case .drain(let session): DispatchQueue.main.async { MainActor.assumeIsolated { drain(session) } }
        case .problem(let session):
            DispatchQueue.main.async { MainActor.assumeIsolated { if state.withLock({ $0.session }) == session { onProblem?() } } }
        }
    }

    @MainActor private static func drain(_ session: Int) {
        let frames: [[PadContact]] = state.withLock { s in
            guard s.isOpen, s.session == session else { return [] }
            defer { s.frames = []; s.scheduled = false }
            return s.frames
        }
        if !frames.isEmpty { onFrames?(frames) }
    }
}

private func touchCallback(device: UnsafeMutableRawPointer?, data: UnsafeRawPointer?, count: Int32, timestamp: Double, frame: Int32) -> Int32 {
    TouchInbox.receive(device: UInt(bitPattern: device), TouchFrame.read(data, count: Int(count), frame: frame, timestamp: timestamp))
    return 0
}
