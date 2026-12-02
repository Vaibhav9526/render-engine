import AppKit

/// Global hold-to-talk. Needs Input Monitoring permission for events while other apps are focused.
public final class PushToTalk {
    private var detector: HoldDetector
    private var global: Any?
    private var local: Any?
    public var onPress: (() -> Void)?
    public var onRelease: (() -> Void)?

    public init(mask: UInt = HoldDetector.controlOption) { detector = HoldDetector(mask: mask) }

    public func start() {
        let handler: (NSEvent) -> Void = { [weak self] event in
            guard let self else { return }
            switch self.detector.update(flags: event.modifierFlags.rawValue) {
            case .pressed?: self.onPress?()
            case .released?: self.onRelease?()
            case nil: break
            }
        }
        global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handler)
        local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { e in handler(e); return e }
    }

    public func stop() {
        if let g = global { NSEvent.removeMonitor(g) }
        if let l = local { NSEvent.removeMonitor(l) }
        global = nil; local = nil
    }
}
