import AppKit
import QuartzCore

/// What a held-keys gesture produced.
public struct SpatialCapture {
    public var gesture: Gesture
    public var focus: CGRect?
    public var element: ElementInfo?
    public var display: CGSize
    public var prompt: String { SpatialPrompt.describe(gesture, element: element, display: display) }
}

/// Records the pointer while the talk keys are held (no Accessibility needed for the trail itself), paints the trail,
/// and on release classifies the gesture. The caller says when the keys go down and up.
public final class SpatialRecorder {
    private let overlay: TrailOverlay
    private var monitors: [Any] = []
    private var trail = Trail()
    private let screen: NSScreen
    public private(set) var isRecording = false

    public init(screen: NSScreen = NSScreen.main ?? NSScreen.screens[0]) {
        self.screen = screen
        overlay = TrailOverlay(screen: screen)
    }

    private func point(_ location: NSPoint) -> (Double, Double) {
        (Double(location.x - screen.frame.minX), Double(screen.frame.maxY - location.y))   // to top-left origin
    }

    public func begin() {
        guard !isRecording else { return }
        isRecording = true
        trail = Trail()
        overlay.show()
        let now = CACurrentMediaTime()
        let p = point(NSEvent.mouseLocation)
        trail.add(x: p.0, y: p.1, at: now)
        overlay.update(trail)
        let move: (NSEvent) -> Void = { [weak self] _ in
            guard let self, self.isRecording else { return }
            let q = self.point(NSEvent.mouseLocation)
            self.trail.add(x: q.0, y: q.1, at: CACurrentMediaTime())
            self.overlay.update(self.trail)
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged], handler: move) { monitors.append(m) }
    }

    /// Stops recording and returns the classified gesture, with the real element under the pointer if Accessibility is on.
    public func end() -> SpatialCapture {
        isRecording = false
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        overlay.release()
        let size = screen.frame.size
        let gesture = trail.classify()
        var element: ElementInfo?
        if let last = trail.points.last, ElementProbe.isAvailable {
            let probe: CGPoint
            switch gesture {
            case let .hover(x, y): probe = CGPoint(x: x, y: y)
            case let .circle(r), let .stroke(r): probe = CGPoint(x: r.midX, y: r.midY)
            case .none: probe = CGPoint(x: last.x, y: last.y)
            }
            element = ElementProbe.elementAt(CGPoint(x: probe.x + screen.frame.minX, y: probe.y + (NSScreen.screens.first?.frame.maxY ?? 0) - screen.frame.maxY))
        }
        return SpatialCapture(gesture: gesture, focus: trail.focusRect(in: size), element: element, display: size)
    }

    public var currentTrail: Trail { trail }
    public func snapshot(background: NSColor, size: CGSize) -> Data? { overlay.snapshot(background: background, size: size) }
}
