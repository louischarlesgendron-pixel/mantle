import AppKit
import CoreAudio
import CoreMediaIO
import MantleCore

/// Knows when an app is using the microphone or the camera, without asking for either
/// permission: it reads Core Audio's and CoreMediaIO's "is running" flags, which any app may
/// read. It listens for changes instead of polling, so it costs nothing while nothing changes.
/// On macOS 14.2 and later it also says which app is recording; before that only that the mic
/// is on. The camera API only says that a camera is on, never which app is using it.
@MainActor
public final class PrivacyMonitor {
    public var onChange: (PrivacyState) -> Void = { _ in }
    public private(set) var state: PrivacyState = .idle
    public private(set) var isRunning = false

    private typealias AudioListener = (AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)
    private typealias CameraListener = (CMIOObjectID, CMIOObjectPropertyAddress, CMIOObjectPropertyListenerBlock)
    private var systemAudio: [AudioListener] = []
    private var deviceAudio: [AudioListener] = []
    private var systemCamera: [CameraListener] = []
    private var deviceCamera: [CameraListener] = []
    private var refreshPending = false
    /// While something is on, look again every few seconds: a second app joining a mic that is
    /// already running changes no device flag.
    private var recheck: Timer?

    public init() {}

    public static var knowsWhichApp: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        let system = AudioObjectID(kAudioObjectSystemObject)
        systemAudio.append(contentsOf: addAudio(system, kAudioHardwarePropertyDevices) { [weak self] in
            self?.rebuildDeviceListeners(); self?.scheduleRefresh()
        })
        if #available(macOS 14.2, *) {
            systemAudio.append(contentsOf: addAudio(system, kAudioHardwarePropertyProcessObjectList) { [weak self] in
                self?.scheduleRefresh()
            })
        }
        systemCamera.append(contentsOf: addCamera(CMIOObjectID(kCMIOObjectSystemObject),
                                                  CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices)) { [weak self] in
            self?.rebuildDeviceListeners(); self?.scheduleRefresh()
        })
        rebuildDeviceListeners()
        refresh()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        removeAll(&systemAudio); removeAll(&deviceAudio)
        removeAll(&systemCamera); removeAll(&deviceCamera)
        recheck?.invalidate(); recheck = nil
        if state != .idle { state = .idle; onChange(state) }
    }

    // MARK: Reading

    public func refresh() {
        refreshPending = false
        guard isRunning else { return }
        let new = PrivacyState(micInUse: micDeviceRunning(), micUsers: micUsers(), cameraInUse: cameraRunning())
        // With the process API, an app is only counted once Core Audio says it is recording:
        // the device flag alone also lights for Mantle's own Volume Mixer and virtual devices.
        let resolved = Self.knowsWhichApp
            ? PrivacyState(micInUse: !new.micUsers.isEmpty, micUsers: new.micUsers, cameraInUse: new.cameraInUse)
            : new
        if resolved != state {
            state = resolved
            onChange(resolved)
        }
        updateRecheck()
    }

    private func scheduleRefresh() {
        // Listeners fire in bursts (a call starting touches several devices): read once.
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func updateRecheck() {
        if state.isActive {
            guard recheck == nil else { return }
            let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            t.tolerance = 1
            RunLoop.main.add(t, forMode: .common)
            recheck = t
        } else {
            recheck?.invalidate(); recheck = nil
        }
    }

    private func micUsers() -> [SensorUser] {
        guard #available(macOS 14.2, *) else { return [] }
        let me = getpid()
        let recording = CA.objectList(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
            .compactMap { id -> AudioProcessInfo? in
                guard (CA.uint32(id, kAudioProcessPropertyIsRunningInput) ?? 0) != 0,
                      let pid = CA.pid(id), pid != me else { return nil }
                return AudioProcessInfo(objectID: id, pid: pid, bundleID: CA.string(id, kAudioProcessPropertyBundleID),
                                        isPlaying: true)
            }
        guard !recording.isEmpty else { return [] }
        return PrivacyGrouping.micUsers(recording, apps: AudioProcesses.runningApps(),
                                        ownBundleID: Bundle.main.bundleIdentifier)
    }

    private func micDeviceRunning() -> Bool {
        inputDevices().contains { (CA.uint32($0, kAudioDevicePropertyDeviceIsRunningSomewhere) ?? 0) != 0 }
    }

    /// Real input devices: anything with an input stream, except aggregates (Mantle's own
    /// Volume Mixer makes one, and it is not a microphone).
    private func inputDevices() -> [AudioObjectID] {
        CA.objectList(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).filter { dev in
            var addr = CA.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(dev, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
            return CA.uint32(dev, kAudioDevicePropertyTransportType) != kAudioDeviceTransportTypeAggregate
        }
    }

    private func cameraRunning() -> Bool {
        Self.cameraDevices().contains { Self.cameraIsRunning($0) }
    }

    static func cmioAddress(_ selector: CMIOObjectPropertySelector) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: selector,
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    static func cameraDevices() -> [CMIOObjectID] {
        var addr = cmioAddress(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &addr, 0, nil, size, &used, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    static func cameraIsRunning(_ id: CMIOObjectID) -> Bool {
        var addr = cmioAddress(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere))
        var value: UInt32 = 0
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        guard CMIOObjectGetPropertyData(id, &addr, 0, nil, size, &used, &value) == noErr else { return false }
        return value != 0
    }

    // MARK: Listening

    private func rebuildDeviceListeners() {
        removeAll(&deviceAudio); removeAll(&deviceCamera)
        guard isRunning else { return }
        for dev in inputDevices() {
            deviceAudio.append(contentsOf: addAudio(dev, kAudioDevicePropertyDeviceIsRunningSomewhere) { [weak self] in
                self?.scheduleRefresh()
            })
        }
        for cam in Self.cameraDevices() {
            deviceCamera.append(contentsOf: addCamera(cam, CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere)) {
                [weak self] in self?.scheduleRefresh()
            })
        }
    }

    private func addAudio(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                          _ handler: @escaping @MainActor () -> Void) -> [AudioListener] {
        var addr = CA.address(selector)
        let block: AudioObjectPropertyListenerBlock = { _, _ in MainActor.assumeIsolated { handler() } }
        guard AudioObjectAddPropertyListenerBlock(object, &addr, DispatchQueue.main, block) == noErr else { return [] }
        return [(object, addr, block)]
    }

    private func addCamera(_ object: CMIOObjectID, _ selector: CMIOObjectPropertySelector,
                           _ handler: @escaping @MainActor () -> Void) -> [CameraListener] {
        var addr = Self.cmioAddress(selector)
        let block: CMIOObjectPropertyListenerBlock = { _, _ in MainActor.assumeIsolated { handler() } }
        guard CMIOObjectAddPropertyListenerBlock(object, &addr, DispatchQueue.main, block) == noErr else { return [] }
        return [(object, addr, block)]
    }

    private func removeAll(_ list: inout [AudioListener]) {
        for (object, addr, block) in list {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(object, &a, DispatchQueue.main, block)
        }
        list.removeAll()
    }

    private func removeAll(_ list: inout [CameraListener]) {
        for (object, addr, block) in list {
            var a = addr
            CMIOObjectRemovePropertyListenerBlock(object, &a, DispatchQueue.main, block)
        }
        list.removeAll()
    }
}
