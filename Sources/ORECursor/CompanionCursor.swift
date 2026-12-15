import AppKit
import QuartzCore

/// Display-linked companion. All coordinates passed by callers use AppKit screen points.
@MainActor
public final class CompanionCursor: NSObject {
    private final class CursorView: NSView {
        var frameToDraw: CompanionMotion.Frame?
        var color = CompanionColor.blue
        var namePill: NamePillMotion.Frame?

        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            guard let frameToDraw, let context = NSGraphicsContext.current?.cgContext else { return }
            CompanionArtwork.draw(frameToDraw, color: color, tip: local(frameToDraw.position),
                                  ghost: local(frameToDraw.ghost), in: context)
            if let namePill { NamePillView.draw(namePill, in: context) }
        }

        func local(_ point: CGPoint) -> CGPoint {
            guard let window else { return .zero }
            return CGPoint(x: point.x - window.frame.minX, y: window.frame.maxY - point.y)
        }

        func bounds(for frame: CompanionMotion.Frame) -> CGRect {
            PenCursor.dirty(local(frame.position), local(frame.ghost)).insetBy(dx: -20, dy: -4)
        }
    }

    private var motion = CompanionMotion()
    private var activity = CompanionActivity.idle
    private var microphone: Float = 0
    private var target: CompanionMotion.Target?
    private var namePillCue: NamePillCue?
    private var namePillMotion = NamePillMotion()
    private var link: CADisplayLink?
    private var sampleTask: Task<Void, Never>?
    private var samplePoint: CGPoint?
    private var sampleTime: TimeInterval = -.infinity
    private var color = CompanionColor.blue
    public var colorChoice = CursorColorChoice.load() {
        didSet {
            guard oldValue != colorChoice else { return }
            tick()
        }
    }
    private let view = CursorView()
    private lazy var window: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = view
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isExcludedFromWindowsMenu = true
        return panel
    }()

    public var onDeparture: (() -> Void)?

    public func setActivity(_ next: CompanionActivity) {
        activity = next
        if next != .listening { microphone = 0 }
        if link == nil, next != .idle || motion.persistent, let screen = NSScreen.main {
            let displayLink = screen.displayLink(target: self, selector: #selector(tick))
            displayLink.add(to: .main, forMode: .common)
            link = displayLink
        }
        tick()
    }

    /// Keeps the guide beside the real pointer all the time, like the product. Call once at launch.
    public func keepVisible() {
        motion.persistent = true
        setActivity(activity)
    }

    public func setMicrophone(_ level: Float) { microphone = level }

    public func setTarget(_ target: CompanionMotion.Target?, namePill: NamePillCue? = nil) {
        self.target = target
        namePillCue = namePill
    }

    public func hasLanded(on beat: Int) -> Bool { motion.beat == beat && motion.phase == .drawing }
    public var isTracking: Bool { link != nil }

    /// Where the guide thinks the person's pointer is. Tests set ORE_SYNTHETIC_POINTER=circle to feed a moving point that only the
    /// guide sees; the real system pointer is never moved.
    static func pointer(now: TimeInterval = CACurrentMediaTime()) -> CGPoint {
        guard ProcessInfo.processInfo.environment["ORE_SYNTHETIC_POINTER"] == "circle", let screen = NSScreen.main?.frame else {
            return NSEvent.mouseLocation
        }
        return CGPoint(x: screen.minX + screen.width * 0.2 + 160 * cos(now * 1.3), y: screen.minY + screen.height * 0.25 + 100 * sin(now * 1.3))
    }

    @objc private func tick() {
        guard link != nil else { return }
        let now = CACurrentMediaTime()
        let mouse = Self.pointer()
        let screens = NSScreen.screens
        let mouseScreen = screens.first(where: { $0.frame.contains(mouse) })
        let wasFollowing = motion.phase == .following
        guard let frame = motion.step(now: now, mouse: mouse, activity: activity, microphone: microphone,
                                      target: target, display: mouseScreen?.frame) else {
            link?.invalidate()
            link = nil
            sampleTask?.cancel()
            sampleTask = nil
            samplePoint = nil
            sampleTime = -.infinity
            color = .blue
            view.frameToDraw = nil
            namePillMotion = NamePillMotion()
            view.namePill = nil
            window.orderOut(nil)
            return
        }
        if wasFollowing && motion.phase == .outbound { onDeparture?() }
        guard let screen = screens.first(where: { $0.frame.contains(frame.position) })
                ?? mouseScreen ?? NSScreen.main else { return }
        let oldBounds = (view.frameToDraw.map { view.bounds(for: $0) } ?? .null).union(view.namePill?.dirtyRect ?? .null)
        let movedScreens = window.frame != screen.frame
        if movedScreens { window.setFrame(screen.frame, display: false) }
        view.frameToDraw = frame
        let activeColor = colorChoice.color ?? color
        view.color = activeColor
        let cue = motion.phase == .drawing && motion.beat == namePillCue?.beat ? namePillCue : nil
        let pill = namePillMotion.step(cue, color: activeColor, now: now)
        view.namePill = pill?.cue.display == screen.frame ? pill : nil
        if movedScreens || !window.isVisible {
            view.needsDisplay = true
            window.orderFrontRegardless()
        } else {
            view.setNeedsDisplay(oldBounds.union(view.bounds(for: frame)).union(view.namePill?.dirtyRect ?? .null))
        }
        if colorChoice == .auto { sampleBackdrop(for: frame.position, now: now) }
    }

    private func sampleBackdrop(for point: CGPoint, now: TimeInterval) {
        guard sampleTask == nil, now - sampleTime >= 0.20 else { return }
        if let last = samplePoint, hypot(last.x - point.x, last.y - point.y) < 10, now - sampleTime < 1.5 { return }
        samplePoint = point
        sampleTime = now
        guard CGPreflightScreenCaptureAccess(), let primary = NSScreen.screens.first else {
            color = .blue
            return
        }
        let rect = CGRect(x: point.x - 12, y: primary.frame.maxY - point.y - 12, width: 24, height: 24)
        let id = CGWindowID(window.windowNumber)
        sampleTask = Task { [weak self] in
            let accent = await BackdropSample.color(at: rect, below: id)
            guard !Task.isCancelled, let self else { return }
            color = accent
            sampleTask = nil
        }
    }
}
