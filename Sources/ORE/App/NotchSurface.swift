import AppKit

/// A small black pill that hangs from the top-centre of a screen, under the notch, and shows what the assistant is doing.
/// It never takes focus or mouse events. All methods must be called on the main thread.
public final class NotchSurface {
    public enum State { case idle, listening, thinking, speaking }

    /// Seconds for a size or appearance change to finish.
    private static let duration = 0.18
    private static let height: CGFloat = 34

    private let screen: NSScreen
    private let panel: NSPanel
    private let view = NotchView()
    private var timer: Timer?
    private var from = NSSize.zero
    private var to = NSSize.zero
    private var started: TimeInterval = 0
    public private(set) var state: State = .idle

    public init(screen: NSScreen) {
        self.screen = screen
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = view
    }

    /// Animate to the size and content of `s`. Going to `.idle` shrinks the pill back into the notch, then hides it.
    public func setState(_ s: State) {
        guard s != state else { return }
        state = s
        view.mode = s
        if s == .idle && !panel.isVisible {
            timer?.invalidate()
            timer = nil
            return
        }
        if s != .idle && !panel.isVisible {
            panel.setFrame(frame(width: 0, height: 0), display: false)
            panel.orderFrontRegardless()
        }
        from = panel.isVisible ? panel.frame.size : .zero
        to = Self.size(for: s)
        started = ProcessInfo.processInfo.systemUptime
        startTimer()
        tick()
    }

    /// Feed the current loudness, 0...1, that drives the listening bars.
    public func setLevel(_ l: Float) {
        view.level = l
    }

    /// Hide immediately, with no animation.
    public func hide() {
        state = .idle
        view.mode = .idle
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
    }

    private static func size(for s: State) -> NSSize {
        switch s {
        case .idle: return .zero
        case .listening, .speaking: return NSSize(width: 150, height: height)
        case .thinking: return NSSize(width: 120, height: height)
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Advance the size transition, keep the top edge flush with the screen, and repaint.
    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let progress = min(max((now - started) / Self.duration, 0), 1)
        let e = CGFloat(WaveformMath.ease(progress))
        let width = from.width + (to.width - from.width) * e
        let height = from.height + (to.height - from.height) * e
        panel.setFrame(frame(width: width, height: height), display: false)
        view.time = now
        view.needsDisplay = true
        if progress >= 1 && state == .idle {
            timer?.invalidate()
            timer = nil
            panel.orderOut(nil)
        }
    }

    /// The panel is anchored at the top edge of the screen and centred horizontally, so it grows downward.
    private func frame(width: CGFloat, height: CGFloat) -> NSRect {
        let f = screen.frame
        return NSRect(x: f.midX - width / 2, y: f.maxY - height, width: width, height: height)
    }
}

/// Draws the black pill and its content. Square top corners sit against the screen edge; bottom corners are rounded.
final class NotchView: NSView {
    var mode: NotchSurface.State = .idle
    var level: Float = 0
    var time: Double = 0

    private let corner: CGFloat = 14
    private let barCount = 5
    private let dotCount = 3

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width, h = bounds.height
        guard w > 0 && h > 0 else { return }
        let r = min(corner, w / 2, h / 2)
        let pill = NSBezierPath()
        pill.move(to: NSPoint(x: 0, y: h))
        pill.line(to: NSPoint(x: w, y: h))
        pill.line(to: NSPoint(x: w, y: r))
        pill.appendArc(withCenter: NSPoint(x: w - r, y: r), radius: r, startAngle: 0, endAngle: -90, clockwise: true)
        pill.line(to: NSPoint(x: r, y: 0))
        pill.appendArc(withCenter: NSPoint(x: r, y: r), radius: r, startAngle: -90, endAngle: -180, clockwise: true)
        pill.close()
        NSColor.black.setFill()
        pill.fill()

        switch mode {
        case .idle: break
        case .listening: drawBars(level: level)
        case .speaking: drawBars(level: 0.4)
        case .thinking: drawDots()
        }
    }

    private func drawBars(level: Float) {
        let barWidth: CGFloat = 4, gap: CGFloat = 5, padding: CGFloat = 8
        let heights = WaveformMath.barHeights(count: barCount, time: time, level: level)
        let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * gap
        var x = (bounds.width - totalWidth) / 2
        let maxHeight = bounds.height - padding * 2
        NSColor.white.setFill()
        for unit in heights {
            let bh = CGFloat(unit) * maxHeight
            let rect = NSRect(x: x, y: bounds.midY - bh / 2, width: barWidth, height: bh)
            NSBezierPath(roundedRect: rect, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
            x += barWidth + gap
        }
    }

    private func drawDots() {
        let diameter: CGFloat = 6, gap: CGFloat = 6
        let opacities = WaveformMath.dotPulse(count: dotCount, time: time)
        let totalWidth = CGFloat(dotCount) * diameter + CGFloat(dotCount - 1) * gap
        var x = (bounds.width - totalWidth) / 2
        for opacity in opacities {
            NSColor.white.withAlphaComponent(CGFloat(opacity)).setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: bounds.midY - diameter / 2, width: diameter, height: diameter)).fill()
            x += diameter + gap
        }
    }
}
