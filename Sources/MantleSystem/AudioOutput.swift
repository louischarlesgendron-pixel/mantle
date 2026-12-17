import Foundation
import CoreAudio
import CoreGraphics

/// A device sound can play through (speakers, headphones, AirPods, a display).
public struct AudioDevice: Identifiable, Hashable, Sendable {
    public let id: AudioDeviceID
    public let name: String
    public let transport: UInt32

    public var symbol: String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("headphone") || lower.contains("casque") { return "headphones" }
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "hifispeaker"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeBuiltIn: return "laptopcomputer"
        default: return "speaker.wave.2"
        }
    }
}

/// The Mac's sound output: which device, its volume and mute. Plain CoreAudio, no permission.
public enum AudioOutput {
    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    public static func defaultDevice() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = address(kAudioHardwarePropertyDefaultOutputDevice)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    @discardableResult
    public static func setDefaultDevice(_ id: AudioDeviceID) -> Bool {
        var dev = id
        var a = address(kAudioHardwarePropertyDefaultOutputDevice)
        let ok = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil,
                                            UInt32(MemoryLayout<AudioDeviceID>.size), &dev) == noErr
        // System sounds follow, like choosing an output in Control Center.
        var b = address(kAudioHardwarePropertyDefaultSystemOutputDevice)
        _ = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &b, 0, nil,
                                       UInt32(MemoryLayout<AudioDeviceID>.size), &dev)
        return ok
    }

    /// Devices with outputs, as the Sound menu lists them.
    public static func outputDevices() -> [AudioDevice] {
        var a = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard hasOutput(id), let name = name(of: id) else { return nil }
            var t: UInt32 = 0
            var tsize = UInt32(MemoryLayout<UInt32>.size)
            var ta = address(kAudioDevicePropertyTransportType)
            _ = AudioObjectGetPropertyData(id, &ta, 0, nil, &tsize, &t)
            // Hidden helper devices (aggregate devices made by apps) have no transport.
            if t == kAudioDeviceTransportTypeAggregate || t == kAudioDeviceTransportTypeVirtual && name.hasPrefix("CA") { return nil }
            return AudioDevice(id: id, name: name, transport: t)
        }
    }

    private static func hasOutput(_ id: AudioDeviceID) -> Bool {
        var a = address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return false }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) } > 0
    }

    public static func name(of id: AudioDeviceID) -> String? {
        var a = address(kAudioObjectPropertyName)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &name) == noErr, let n = name else { return nil }
        return n.takeRetainedValue() as String
    }

    /// Some devices set volume on the main element, others per channel (1 and 2).
    private static func volumeElements(_ id: AudioDeviceID) -> [AudioObjectPropertyElement] {
        var main = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput)
        if AudioObjectHasProperty(id, &main) { return [kAudioObjectPropertyElementMain] }
        return [1, 2].filter { var a = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, $0); return AudioObjectHasProperty(id, &a) }
    }

    /// 0...1, or nil when the device has no volume control (some HDMI outputs).
    public static func volume(of id: AudioDeviceID? = defaultDevice()) -> Double? {
        guard let id else { return nil }
        let values: [Double] = volumeElements(id).compactMap { e in
            var a = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, e)
            var v = Float32(0)
            var size = UInt32(MemoryLayout<Float32>.size)
            return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? Double(v) : nil
        }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    public static func setVolume(_ value: Double, of id: AudioDeviceID? = defaultDevice()) {
        guard let id else { return }
        var v = Float32(min(max(value, 0), 1))
        for e in volumeElements(id) {
            var a = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, e)
            _ = AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        }
        if v > 0, isMuted(id) == true { setMuted(false, id) }
    }

    public static func isMuted(_ id: AudioDeviceID? = defaultDevice()) -> Bool? {
        guard let id else { return nil }
        var a = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        guard AudioObjectHasProperty(id, &a) else { return nil }
        var m = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &m) == noErr ? m != 0 : nil
    }

    public static func setMuted(_ muted: Bool, _ id: AudioDeviceID? = defaultDevice()) {
        guard let id else { return }
        var a = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        var m = UInt32(muted ? 1 : 0)
        _ = AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m)
    }
}

/// The built-in display's brightness, through the same private service the brightness keys
/// use. Loaded at run time: if a macOS update removes it, the slider just hides.
public enum DisplayBrightness {
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getFn: Get? = handle.flatMap { dlsym($0, "DisplayServicesGetBrightness") }.map { unsafeBitCast($0, to: Get.self) }
    private static let setFn: Set? = handle.flatMap { dlsym($0, "DisplayServicesSetBrightness") }.map { unsafeBitCast($0, to: Set.self) }

    private static var builtIn: UInt32? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    /// 0...1, or nil when there is no built-in display (lid closed) or no access.
    public static func get() -> Double? {
        guard let getFn, let d = builtIn else { return nil }
        var v: Float = 0
        return getFn(d, &v) == 0 ? Double(v) : nil
    }

    public static func set(_ value: Double) {
        guard let setFn, let d = builtIn else { return }
        _ = setFn(d, Float(min(max(value, 0), 1)))
    }
}
