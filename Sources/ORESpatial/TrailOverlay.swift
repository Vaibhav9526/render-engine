import AppKit
import QuartzCore

/// Click-through window over one display that paints the trail while the keys are held and fades it out after release.
public final class TrailOverlay {
    private final class TrailView: NSView {
        var trail = Trail()
        var releasedAt: Double?
        var showTicks = true
        override var isFlipped: Bool { true }       // top-left origin, same as Trail
        override var isOpaque: Bool { false }
        override func draw(_ dirtyRect: NSRect) {
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            let now = CACurrentMediaTime()
            ctx.setLineCap(.butt); ctx.setLineJoin(.round)
            let c = TrailStyle.strokeColor
            for s in TrailStyle.segments(trail, now: now, releasedAt: releasedAt) {
                ctx.setStrokeColor(CGColor(red: c.r, green: c.g, blue: c.b, alpha: s.alpha))
                ctx.setLineWidth(s.width)
                ctx.move(to: s.from); ctx.addLine(to: s.to); ctx.strokePath()
            }
            if showTicks, releasedAt == nil, let last = trail.points.last {
                let t = TrailStyle.tickColor
                ctx.setFillColor(CGColor(red: t.r, green: t.g, blue: t.b, alpha: 0.95))
                for r in TrailStyle.tickRects(cursor: CGPoint(x: last.x, y: last.y)) { ctx.fill(r) }
            }
        }
    }

    private let window: NSWindow
    private let view = TrailView()
    private var timer: Timer?
    public let displayFrame: CGRect

    public init(screen: NSScreen = NSScreen.main ?? NSScreen.screens[0]) {
        displayFrame = screen.frame
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        view.frame = CGRect(origin: .zero, size: screen.frame.size)
        window.contentView = view
    }

    public func show() {
        view.trail = Trail(); view.releasedAt = nil
        window.orderFrontRegardless()
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.view.needsDisplay = true }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    public func update(_ trail: Trail) { view.trail = trail }

    /// Keys let go: the highlight fades over `TrailStyle.fadeAfterRelease`, then the window closes.
    public func release() {
        view.releasedAt = CACurrentMediaTime()
        DispatchQueue.main.asyncAfter(deadline: .now() + TrailStyle.fadeAfterRelease + 0.1) { [weak self] in self?.hide() }
    }

    public func hide() {
        timer?.invalidate(); timer = nil
        window.orderOut(nil)
    }

    /// Renders the overlay's current content to a PNG over a plain background, for headless checks.
    public func snapshot(background: NSColor, size: CGSize, now: Double? = nil) -> Data? {
        let probe = TrailView(frame: CGRect(origin: .zero, size: size))
        probe.trail = view.trail; probe.releasedAt = view.releasedAt
        guard let rep = probe.bitmapImageRepForCachingDisplay(in: probe.bounds) else { return nil }
        probe.cacheDisplay(in: probe.bounds, to: rep)
        let out = NSImage(size: size)
        out.lockFocus(); background.setFill(); NSRect(origin: .zero, size: size).fill()
        NSImage(cgImage: rep.cgImage!, size: size).draw(in: NSRect(origin: .zero, size: size))
        out.unlockFocus()
        guard let tiff = out.tiffRepresentation, let r = NSBitmapImageRep(data: tiff) else { return nil }
        return r.representation(using: .png, properties: [:])
    }
}
