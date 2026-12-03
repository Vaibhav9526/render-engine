import AppKit
import QuartzCore

/// What a held-keys gesture produced, before the slow parts (element probe, screenshot) run.
public struct SpatialCapture {
    public var gesture: Gesture
    public var focus: CGRect?                // display points, top left origin, on `displayFrame`'s display
    public var display: CGSize
    public var displayID: CGDirectDisplayID
    public var displayFrame: CGRect         // cocoa frame of that display
    public var scale: CGFloat               // backing scale (2 on Retina)
    public var probePoint: CGPoint          // where to look for the element, global top-left coordinates
    public var overlayWindowIDs: [CGWindowID]
    public var element: ElementInfo?
    public init(gesture: Gesture, focus: CGRect?, display: CGSize, displayID: CGDirectDisplayID, displayFrame: CGRect, scale: CGFloat,
                probePoint: CGPoint, overlayWindowIDs: [CGWindowID], element: ElementInfo?) {
        self.gesture = gesture; self.focus = focus; self.display = display; self.displayID = displayID; self.displayFrame = displayFrame
        self.scale = scale; self.probePoint = probePoint; self.overlayWindowIDs = overlayWindowIDs; self.element = element
    }
    public var prompt: String { SpatialPrompt.describe(gesture, element: element, display: display) }
}

/// Records the pointer while the talk keys are held (no Accessibility needed for the trail itself), paints the trail,
/// and on release classifies the gesture. The caller says when the keys go down and up. Main thread only.
public final class SpatialRecorder {
    private var overlay: TrailOverlay?
    private var monitors: [Any] = []
    private var trail = Trail()
    private let fixedScreen: NSScreen?
    private var screen: NSScreen
    public private(set) var isRecording = false

    /// With no screen the recorder follows the pointer: each `begin()` uses the display under it.
    public init(screen: NSScreen? = nil) {
        fixedScreen = screen
        self.screen = screen ?? NSScreen.main ?? NSScreen.screens[0]
    }

    deinit { removeMonitors(); overlay?.hide() }

    static func screenUnderPointer(_ location: NSPoint = NSEvent.mouseLocation) -> NSScreen {
        let screens = NSScreen.screens
        guard let i = SpatialSpace.displayIndex(containing: location, frames: screens.map(\.frame)) else { return NSScreen.main ?? screens[0] }
        return screens[i]
    }

    private func point(_ location: NSPoint) -> (Double, Double) {
        let p = SpatialSpace.local(fromCocoa: location, screenFrame: screen.frame)
        return (Double(p.x), Double(p.y))
    }

    private func removeMonitors() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
    }

    public func begin() {
        guard !isRecording else { return }
        isRecording = true
        screen = fixedScreen ?? Self.screenUnderPointer()
        if overlay == nil || overlay!.displayFrame != screen.frame { overlay?.hide(); overlay = TrailOverlay(screen: screen) }
        trail = Trail()
        overlay!.show()
        let p = point(NSEvent.mouseLocation)
        trail.add(x: p.0, y: p.1, at: CACurrentMediaTime())
        overlay!.update(trail)
        let move: (NSEvent) -> Void = { [weak self] _ in self?.sample() }
        let types: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        // The global monitor sees other apps' events; the local one sees events in our own windows (the Settings window).
        if let m = NSEvent.addGlobalMonitorForEvents(matching: types, handler: move) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: types, handler: { [weak self] e in self?.sample(); return e }) { monitors.append(m) }
    }

    private func sample() {
        guard isRecording else { return }
        let q = point(NSEvent.mouseLocation)
        trail.add(x: q.0, y: q.1, at: CACurrentMediaTime())
        overlay?.update(trail)
    }

    /// Stops recording and returns the classified gesture. The element and the crop come from `SpatialQuestionBuilder`.
    public func end() -> SpatialCapture {
        if isRecording { sample() }                      // a resting pointer sends no events: close the trail at the release time
        isRecording = false
        removeMonitors()
        overlay?.release()
        let size = screen.frame.size
        let gesture = trail.classify()
        let probeLocal: CGPoint? = {
            switch gesture {
            case let .hover(x, y): return CGPoint(x: x, y: y)
            case let .circle(r), let .stroke(r): return CGPoint(x: r.midX, y: r.midY)
            case .none: return trail.points.last.map { CGPoint(x: $0.x, y: $0.y) }
            }
        }()
        let primaryHeight = NSScreen.screens.first?.frame.height ?? size.height
        let global = probeLocal.map { SpatialSpace.global(fromLocal: $0, screenFrame: screen.frame, primaryHeight: primaryHeight) } ?? .zero
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        return SpatialCapture(gesture: gesture, focus: trail.focusRect(in: size), display: size, displayID: id, displayFrame: screen.frame,
                              scale: screen.backingScaleFactor, probePoint: global,
                              overlayWindowIDs: overlay.map { [$0.windowID] } ?? [], element: nil)
    }

    public var currentTrail: Trail { trail }
    public func snapshot(background: NSColor, size: CGSize) -> Data? { overlay?.snapshot(background: background, size: size) }
}
