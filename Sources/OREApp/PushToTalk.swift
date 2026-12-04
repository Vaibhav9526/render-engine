import AppKit

public struct TalkChord {
    public enum Event: Equatable { case pressed, released }
    public private(set) var held = false
    public init() {}

    public mutating func update(_ flags: NSEvent.ModifierFlags) -> Event? {
        let nowHeld = flags.contains([.control, .option])
        guard nowHeld != held else { return nil }
        held = nowHeld
        return held ? .pressed : .released
    }
}

final class PushToTalk {
    private var chord = TalkChord()
    private var dictation = DictationChord()
    private var local: Any?
    private var global: Any?
    var onEvent: ((TalkChord.Event) -> Void)?
    var onDictation: ((DictationChord.Event) -> Void)?

    func updateMonitoring(globalEnabled: Bool) {
        if local == nil {
            local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                self?.handle(event)
                return event
            }
        }
        if globalEnabled && global == nil {
            global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in self?.handle(event) }
        } else if !globalEnabled, let token = global {
            NSEvent.removeMonitor(token)
            global = nil
            if let event = chord.update(NSEvent.modifierFlags) { onEvent?(event) }
        }
    }

    private func handle(_ event: NSEvent) {
        if let event = chord.update(event.modifierFlags) { onEvent?(event) }
        if let event = dictation.update(event.modifierFlags) { onDictation?(event) }
    }

    deinit {
        if let local { NSEvent.removeMonitor(local) }
        if let global { NSEvent.removeMonitor(global) }
    }
}
