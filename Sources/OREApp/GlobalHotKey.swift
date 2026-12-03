import AppKit
import Carbon.HIToolbox

/// A system-wide key combination through the Carbon hot key API. Unlike watching modifier keys, it needs NO permission
/// (no Input Monitoring, no Accessibility), and it reports both the press and the release, so it can drive hold-to-talk.
/// Only keys with a non-modifier key work (Control+Option+Space); a bare Control+Option still needs Input Monitoring.
public final class GlobalHotKey {
    private static var registry: [UInt32: GlobalHotKey] = [:]
    private static var nextID: UInt32 = 1
    private static var handlerInstalled = false

    let keyCode: UInt32
    let modifiers: UInt32
    private let id: UInt32
    private var reference: EventHotKeyRef?
    public var onPressed: (() -> Void)?
    public var onReleased: (() -> Void)?
    public var isRegistered: Bool { reference != nil }

    public init(keyCode: Int, modifiers: Int) {
        self.keyCode = UInt32(keyCode)
        self.modifiers = UInt32(modifiers)
        id = Self.nextID
        Self.nextID += 1
    }

    deinit { unregister() }

    @discardableResult
    public func register() -> Bool {
        guard reference == nil else { return true }
        Self.installHandlerOnce()
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4F524531), id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        reference = ref
        Self.registry[id] = self
        return true
    }

    public func unregister() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        Self.registry[id] = nil
    }

    private static func installHandlerOnce() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            DispatchQueue.main.async { GlobalHotKey.registry[hotKeyID.id].map { pressed ? $0.onPressed?() : $0.onReleased?() } }
            return noErr
        }, specs.count, &specs, nil, nil)
    }
}
