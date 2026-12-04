import AppKit
import QuartzCore

/// How the pen cursor looks, from the reference screen recording: a small blue play-glyph triangle with a fainter, smaller
/// grey triangle behind it that trails a moment late.
public enum PenCursorStyle {
    public static let size: CGFloat = 16
    public static let blue = (r: 0.184, g: 0.420, b: 1.0)            // #2F6BFF
    public static let ghostColor = (r: 0.52, g: 0.54, b: 0.58)
    public static let ghostScale: CGFloat = 0.55
    public static let ghostOpacity: CGFloat = 0.35
    public static let ghostLag: TimeInterval = 0.08

    /// A right-pointing triangle (the play glyph) whose centroid sits at `center`, so the pen tip is at its middle.
    public static func triangle(center: CGPoint, size: CGFloat) -> [CGPoint] {
        let halfBase = size * 0.5
        let depth = size * 0.9                     // tip distance from the base
        let cx = depth / 3                         // the centroid is a third of the depth from the base
        return [CGPoint(x: center.x - cx, y: center.y - halfBase),
                CGPoint(x: center.x - cx, y: center.y + halfBase),
                CGPoint(x: center.x - cx + depth, y: center.y)]
    }
}

/// Samples the triangle's own recent path. Below the movement floor the
/// afterimage merges with the current triangle, even if old samples remain.
struct PenTrail {
    private var history: [(time: TimeInterval, point: CGPoint)] = []
    private var speed: CGFloat = 0
    private let lag: TimeInterval

    init(lag: TimeInterval = PenCursorStyle.ghostLag) { self.lag = lag }

    mutating func record(_ point: CGPoint, at time: TimeInterval) {
        if let last = history.last {
            guard time > last.time else { return }
            speed = hypot(point.x - last.point.x, point.y - last.point.y) / (time - last.time)
        }
        history.append((time, point))
        while history.count > 2, history[1].time <= time - lag { history.removeFirst() }
    }

    var opacity: CGFloat {
        let strength = min(1, max(0, (speed - 4) / 496))
        return PenCursorStyle.ghostOpacity * strength
    }

    func ghost(at position: CGPoint) -> CGPoint {
        guard opacity > 0, let now = history.last, let first = history.first else { return position }
        let when = now.time - lag
        var past = first.point
        if when > first.time, let next = history.dropFirst().first {
            let fraction = min(1, (when - first.time) / (next.time - first.time))
            past.x += (next.point.x - past.x) * fraction
            past.y += (next.point.y - past.y) * fraction
        }
        let p = min(1, (speed - 4) / 116)
        let blend = p * p * (3 - 2 * p)
        return CGPoint(x: position.x + (past.x - position.x) * blend,
                       y: position.y + (past.y - position.y) * blend)
    }
}

/// Follows a target supplied every frame: a critically damped spring for the triangle and a ghost that replays the
/// triangle's own path about 80 ms late. Pure, stepped in display time.
public struct PenFollower {
    public private(set) var position: CGPoint
    private var spring: GuideSpring
    private var trail: PenTrail
    private var clock: TimeInterval = 0
    private let lag: TimeInterval

    public init(at point: CGPoint, rate: Double = 26, lag: TimeInterval = PenCursorStyle.ghostLag) {
        position = point
        spring = GuideSpring(position: point, rate: rate)
        self.lag = lag
        trail = PenTrail(lag: lag)
        trail.record(point, at: 0)
    }

    public mutating func step(toward target: CGPoint, elapsed: TimeInterval) {
        guard elapsed > 0 else { return }
        spring.step(toward: target, elapsed: min(elapsed, 0.1))
        clock += min(elapsed, 0.1)
        position = spring.position
        trail.record(position, at: clock)
    }

    /// Where the triangle was `lag` seconds ago.
    public var ghost: CGPoint { trail.ghost(at: position) }
    public var ghostOpacity: CGFloat { trail.opacity }

    public mutating func jump(to point: CGPoint) {
        spring = GuideSpring(position: point, rate: 26)
        position = point
        trail = PenTrail(lag: lag)
        trail.record(point, at: clock)
    }
}

/// The pen cursor: a click-through window over one display, above full-screen apps. The caller supplies the target each
/// frame (from its display link) in display points with a top-left origin; `hide()` removes it. The real pointer is untouched.
public final class PenCursor {
    private final class PenView: NSView {
        var tip = CGPoint.zero
        var ghost = CGPoint.zero
        var ghostOpacity: CGFloat = 0
        override var isFlipped: Bool { true }
        override var isOpaque: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            PenCursor.draw(tip: tip, ghost: ghost, opacity: ghostOpacity, in: NSGraphicsContext.current?.cgContext)
        }
    }

    private let window: NSWindow
    private let view = PenView()
    private var follower: PenFollower?
    private var last: TimeInterval = 0
    public let displayFrame: CGRect
    public var windowID: CGWindowID { CGWindowID(window.windowNumber) }
    public private(set) var isVisible = false

    public init(screen: NSScreen = NSScreen.main ?? NSScreen.screens[0]) {
        displayFrame = screen.frame
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.canHide = false
        view.frame = CGRect(origin: .zero, size: screen.frame.size)
        window.contentView = view
    }

    deinit { window.orderOut(nil) }

    /// Canvas points to display points (both top left origin); the canvas is the screen scaled down to the renderer's limit.
    public static func displayPoint(_ point: CGPoint, canvas: CGSize, display: CGSize) -> CGPoint {
        CGPoint(x: point.x * display.width / max(canvas.width, 1), y: point.y * display.height / max(canvas.height, 1))
    }

    /// Move toward `point` (display points, top left origin). The first call after `hide()` lands there at once.
    public func move(to point: CGPoint, now: TimeInterval = CACurrentMediaTime()) {
        let before = (view.tip, view.ghost)
        if follower == nil { follower = PenFollower(at: point); last = now }
        follower!.step(toward: point, elapsed: now - last)
        last = now
        view.tip = follower!.position
        view.ghost = follower!.ghost
        view.ghostOpacity = follower!.ghostOpacity
        if !isVisible { isVisible = true; window.orderFrontRegardless(); view.needsDisplay = true; return }
        let r = Self.dirty(before.0, before.1).union(Self.dirty(view.tip, view.ghost))
        view.setNeedsDisplay(r)
    }

    public func hide() {
        isVisible = false
        follower = nil
        window.orderOut(nil)
    }

    static func dirty(_ tip: CGPoint, _ ghost: CGPoint) -> CGRect {
        let pad = PenCursorStyle.size * 1.2
        return CGRect(x: tip.x - pad, y: tip.y - pad, width: pad * 2, height: pad * 2)
            .union(CGRect(x: ghost.x - pad, y: ghost.y - pad, width: pad * 2, height: pad * 2))
    }

    static func draw(tip: CGPoint, ghost: CGPoint, opacity: CGFloat, in context: CGContext?) {
        guard let ctx = context else { return }
        func fill(_ pts: [CGPoint], _ c: (r: Double, g: Double, b: Double), alpha: CGFloat) {
            ctx.setFillColor(CGColor(red: c.r, green: c.g, blue: c.b, alpha: alpha))
            ctx.move(to: pts[0]); pts.dropFirst().forEach { ctx.addLine(to: $0) }
            ctx.closePath(); ctx.fillPath()
        }
        ctx.setLineJoin(.round)
        fill(PenCursorStyle.triangle(center: ghost, size: PenCursorStyle.size * PenCursorStyle.ghostScale), PenCursorStyle.ghostColor, alpha: opacity)
        fill(PenCursorStyle.triangle(center: tip, size: PenCursorStyle.size), PenCursorStyle.blue, alpha: 1)
    }

    /// Renders the triangle with its ghost over a plain backdrop, for headless checks.
    public static func snapshot(background: NSColor, size: CGSize, tip: CGPoint, ghost: CGPoint) -> Data? {
        let view = PenView(frame: CGRect(origin: .zero, size: size))
        view.tip = tip; view.ghost = ghost
        view.ghostOpacity = tip == ghost ? 0 : PenCursorStyle.ghostOpacity
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let out = NSImage(size: size)
        out.lockFocus(); background.setFill(); NSRect(origin: .zero, size: size).fill()
        NSImage(cgImage: rep.cgImage!, size: size).draw(in: NSRect(origin: .zero, size: size))
        out.unlockFocus()
        guard let tiff = out.tiffRepresentation, let r = NSBitmapImageRep(data: tiff) else { return nil }
        return r.representation(using: .png, properties: [:])
    }
}
