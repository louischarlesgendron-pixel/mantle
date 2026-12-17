import AppKit
import CoreAudio
import AudioToolbox
import MantleCore

// Per-app volume, built on Core Audio process taps (macOS 14.2+). For an app set to
// anything but 100%, Mantle taps that app's audio (which mutes the app's own output while
// the tap is read), scales it, and plays it to the current output device through a private
// aggregate device. At 100% the tap is removed and the app plays untouched. No driver.

// MARK: - Reading Core Audio properties

enum CA {
    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var addr = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func pid(_ object: AudioObjectID) -> pid_t? {
        var addr = address(kAudioProcessPropertyPID)
        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        return AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let err = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0) }
        guard err == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    static func objectList(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var addr = address(selector)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func defaultOutputDevice() -> AudioDeviceID? {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let err = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return err == noErr && id != kAudioObjectUnknown ? id : nil
    }

    static func defaultOutputUID() -> String? {
        defaultOutputDevice().flatMap { string($0, kAudioDevicePropertyDeviceUID) }
    }
}

public enum AudioProcesses {
    /// Every process Core Audio is tracking, with whether it is playing sound right now.
    public static func list() -> [AudioProcessInfo] {
        guard #available(macOS 14.2, *) else { return [] }
        return CA.objectList(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).compactMap { id in
            guard let pid = CA.pid(id) else { return nil }
            return AudioProcessInfo(objectID: id, pid: pid,
                                    bundleID: CA.string(id, kAudioProcessPropertyBundleID),
                                    isPlaying: (CA.uint32(id, kAudioProcessPropertyIsRunningOutput) ?? 0) != 0)
        }
    }

    /// Regular running apps, for names, icons and grouping helpers.
    @MainActor
    public static func runningApps() -> [MixerGrouping.RunningApp] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let id = app.bundleIdentifier else { return nil }
            return MixerGrouping.RunningApp(bundleID: id, name: app.localizedName ?? id, pid: app.processIdentifier,
                                            isRegular: app.activationPolicy == .regular)
        }
    }
}

public enum AppVolumeError: Error, CustomStringConvertible {
    case unsupported
    case noOutputDevice
    case coreAudio(String, OSStatus)

    public var description: String {
        switch self {
        case .unsupported: return "Per-app volume needs macOS 14.2 or later."
        case .noOutputDevice: return "No sound output device."
        case .coreAudio(let step, let status): return "\(step) failed (\(status))."
        }
    }
}

// MARK: - One tapped app

/// Values shared with the real-time audio thread. Single Float/Bool stores are atomic on
/// Apple silicon, and a slightly stale gain for one buffer is harmless.
final class TapLevels: @unchecked Sendable {
    var target: Float
    var current: Float
    /// Set once any non-silent sample arrives (tells a working tap from a blocked one).
    var heardSound = false
    init(_ gain: Float) { target = gain; current = gain }
}

@available(macOS 14.2, *)
final class ProcessTap {
    let processObjectIDs: [AudioObjectID]
    let outputUID: String
    let levels: TapLevels
    let started = Date()
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "app.mantle.mixer", qos: .userInteractive)

    init(processObjectIDs: [AudioObjectID], outputUID: String, gain: Float) throws {
        self.processObjectIDs = processObjectIDs
        self.outputUID = outputUID
        self.levels = TapLevels(gain)
        do { try build() } catch { teardown(); throw error }
    }

    deinit { teardown() }

    private func build() throws {
        let desc = CATapDescription(stereoMixdownOfProcesses: processObjectIDs)
        desc.uuid = UUID()
        desc.name = "Mantle Volume Mixer"
        desc.isPrivate = true
        // The app's own output goes quiet only while Mantle is reading (and replaying) it.
        desc.muteBehavior = CATapMuteBehavior.mutedWhenTapped
        var status = AudioHardwareCreateProcessTap(desc, &tapID)
        guard status == noErr else { throw AppVolumeError.coreAudio("Creating the audio tap", status) }

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Mantle Volume Mixer",
            kAudioAggregateDeviceUIDKey: "app.mantle.mixer." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        status = AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregateID)
        guard status == noErr else { throw AppVolumeError.coreAudio("Creating the mixer device", status) }

        let levels = self.levels
        status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { _, input, _, output, _ in
            ProcessTap.render(input: input, output: output, levels: levels)
        }
        guard status == noErr, let procID else { throw AppVolumeError.coreAudio("Starting audio", status) }
        status = AudioDeviceStart(aggregateID, procID)
        guard status == noErr else { throw AppVolumeError.coreAudio("Starting audio", status) }
    }

    func teardown() {
        if aggregateID != kAudioObjectUnknown, let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    /// Real-time audio thread: copy the tapped stereo audio to the output, scaled.
    /// The aggregate lists the output device's own inputs (a headset mic, say) before the
    /// tap, so the tap is the last two input channels.
    static func render(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>,
                       levels: TapLevels) {
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outs = UnsafeMutableAudioBufferListPointer(output)

        // Locate the tap's left and right channels: (buffer, channels in it, channel index).
        var sources: [(UnsafeMutablePointer<Float>, Int, Int, Int)] = [] // data, stride, offset, frames
        sources.reserveCapacity(2)
        for buffer in ins.reversed() where sources.count < 2 {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = max(1, Int(buffer.mNumberChannels))
            let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * n)
            for ch in stride(from: n - 1, through: 0, by: -1) where sources.count < 2 {
                sources.insert((data, n, ch, frames), at: 0)
            }
        }

        let from = levels.current, to = levels.target
        for buffer in outs {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = max(1, Int(buffer.mNumberChannels))
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            let frames = count / n
            var heard = false
            for f in 0..<frames {
                for ch in 0..<n {
                    var sample: Float = 0
                    if ch < 2, !sources.isEmpty {
                        let s = sources[min(ch, sources.count - 1)]
                        if f < s.3 { sample = s.0[f * s.1 + s.2] }
                    }
                    if sample != 0 { heard = true }
                    data[f * n + ch] = sample
                }
            }
            if heard { levels.heardSound = true }
            MixerLevel.apply(UnsafeMutableBufferPointer(start: data, count: frames * n), from: from, to: to)
        }
        levels.current = to
    }
}

// MARK: - The engine

/// Keeps one tap per app that isn't at 100%, and rebuilds them when the app's processes or
/// the output device change.
@MainActor
public final class AppVolumeEngine {
    public static var isSupported: Bool {
        if #available(macOS 14.2, *) { return true } else { return false }
    }

    private var taps: [String: AnyObject] = [:]

    public init() {}

    /// Apps with a tap right now.
    public var activeIDs: Set<String> { Set(taps.keys) }

    /// Makes the taps match `levels` for the apps currently known. Returns per-app errors.
    @discardableResult
    public func apply(levels: [String: Double], apps: [MixerApp]) -> [String: AppVolumeError] {
        guard #available(macOS 14.2, *) else { return [:] }
        var errors: [String: AppVolumeError] = [:]
        let output = CA.defaultOutputUID()
        var keep = Set<String>()
        for app in apps {
            guard let level = levels[app.id], !MixerLevel.isNeutral(level) else { continue }
            guard let output else { errors[app.id] = .noOutputDevice; continue }
            let gain = Float(MixerLevel.clamp(level))
            keep.insert(app.id)
            if let tap = taps[app.id] as? ProcessTap,
               tap.outputUID == output, Set(tap.processObjectIDs) == Set(app.processObjectIDs) {
                tap.levels.target = gain
                continue
            }
            (taps[app.id] as? ProcessTap)?.teardown()
            taps[app.id] = nil
            do {
                taps[app.id] = try ProcessTap(processObjectIDs: app.processObjectIDs, outputUID: output, gain: gain)
            } catch let e as AppVolumeError {
                errors[app.id] = e
            } catch {
                errors[app.id] = .coreAudio("Setting the volume", -1)
            }
        }
        for id in taps.keys where !keep.contains(id) { stop(id) }
        return errors
    }

    /// Taps that have run for a while on a playing app without receiving a single sample:
    /// the usual sign that macOS hasn't allowed system audio access, which would leave the
    /// app silent. The caller stops them and explains.
    public func silentTaps(playing: Set<String>, olderThan seconds: TimeInterval = 3) -> [String] {
        guard #available(macOS 14.2, *) else { return [] }
        return taps.compactMap { id, obj in
            guard let tap = obj as? ProcessTap, playing.contains(id), tap.levels.target > 0,
                  !tap.levels.heardSound, Date().timeIntervalSince(tap.started) > seconds else { return nil }
            return id
        }
    }

    public func stop(_ id: String) {
        if #available(macOS 14.2, *) { (taps[id] as? ProcessTap)?.teardown() }
        taps[id] = nil
    }

    public func stopAll() {
        for id in Array(taps.keys) { stop(id) }
    }
}
