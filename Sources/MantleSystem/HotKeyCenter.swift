import Carbon.HIToolbox
import Foundation
import MantleCore

/// Global shortcuts through Carbon's RegisterEventHotKey. It is old but still the
/// supported way to get system-wide hot keys, and it needs no permission.
@MainActor
public final class HotKeyCenter {
    public static let shared = HotKeyCenter()

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: @MainActor () -> Void] = [:]
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?
    /// Shortcuts macOS refused, usually because another app already owns them.
    public private(set) var failed: [KeyCombo] = []

    private init() {}

    public func unregisterAll() {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs.removeAll()
        handlers.removeAll()
        failed.removeAll()
    }

    /// Returns false if macOS refused the combination.
    @discardableResult
    public func register(_ combo: KeyCombo, handler: @escaping @MainActor () -> Void) -> Bool {
        installHandlerIfNeeded()
        guard combo.isValid else { failed.append(combo); return false }
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4D4E544C), id: id)  // 'MNTL'
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers.carbonFlags, hotKeyID,
                                         GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else {
            failed.append(combo)
            return false
        }
        refs[id] = ref
        handlers[id] = handler
        return true
    }

    fileprivate func fire(_ id: UInt32) {
        handlers[id]?()
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let id = hotKeyID.id
            DispatchQueue.main.async {
                MainActor.assumeIsolated { () -> Void in HotKeyCenter.shared.fire(id) }
            }
            return noErr
        }, 1, &spec, nil, &eventHandler)
    }
}
