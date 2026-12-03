import AppKit

/// A small black pill that hangs from the top-centre of a screen, under the notch, and shows what the assistant is doing.
/// It never takes focus or mouse events. All methods must be called on the main thread.
public final class NotchSurface {
    public enum State { case idle, listening, thinking, speaking }

    /// Seconds for a size or appearance change to finish.
    private static let duration = 0.18
    private static let height: CGFloat = 46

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

    /// Show the mouth shape for a word as it is spoken (it relaxes to closed shortly after).
    public func speakWord(_ word: String) {
        view.mouth = UIAssets.Mouth.forWord(word)
        view.mouthSetAt = ProcessInfo.processInfo.systemUptime
    }

    /// Feed the current loudness, 0...1, that drives the listening bars.
    public func setLevel(_ l: Float) {
        view.level = l
    }

    /// Render the pill in `state` (with the given mouth) into a PNG at 4x, with no window involved. For previews and docs.
    public static func previewPNG(state: State, mouth: UIAssets.Mouth, time: Double = 1, level: Float = 0.7) -> Data? {
        let size = Self.size(for: state)
        guard size.width > 0 else { return nil }
        let view = NotchView(frame: NSRect(origin: .zero, size: size))
        view.mode = state
        view.mouth = mouth
        view.mouthSetAt = time
        view.time = time + 0.05
        view.level = level
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        let scale: CGFloat = 4
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        let big = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: big)
        NSGraphicsContext.current?.cgContext.scaleBy(x: scale, y: scale)
        view.displayIgnoringOpacity(view.bounds, in: NSGraphicsContext.current!)
        NSGraphicsContext.restoreGraphicsState()
        return big.representation(using: .png, properties: [:])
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
        case .listening, .speaking: return NSSize(width: 230, height: height)
        case .thinking: return NSSize(width: 200, height: height)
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
    var mouth: UIAssets.Mouth = .closed
    var mouthSetAt: Double = 0
    private var nextBlink: Double = 0
    private var blinkUntil: Double = 0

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

        guard mode != .idle else { return }
        drawMascot()
        let word = statusWord()
        switch mode {
        case .idle: break
        case .listening: drawBars(level: level)
        case .speaking: drawBars(level: 0.4)
        case .thinking: drawDots()
        }
    }

    /// The state in words, as the reference's pill shows (\"Speaking\"): drawn between the mascot and the animation.
    private func statusWord() -> String {
        let word: String
        switch mode {
        case .listening: word = "Listening"
        case .thinking: word = "Thinking"
        case .speaking: word = "Speaking"
        case .idle: word = ""
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white]
        let str = NSAttributedString(string: word, attributes: attrs)
        let size = str.size()
        str.draw(at: NSPoint(x: 52, y: bounds.midY - size.height / 2))
        return word
    }

    /// Pen Buddy on a paper-coloured badge at the left of the pill; blinks every few seconds, mouth follows the words.
    private func drawMascot() {
        let size: CGFloat = 34
        let rect = NSRect(x: 8, y: bounds.midY - size / 2, width: size, height: size)
        NSColor(red: 0.984, green: 0.969, blue: 0.933, alpha: 0.96).setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: -2, dy: -2)).fill()
        if nextBlink == 0 { nextBlink = time + 2 }   // first blink after a couple of seconds, not on the first frame
        if time >= nextBlink { blinkUntil = time + 0.12; nextBlink = time + Double.random(in: 2.5...5) }
        var shown = mouth
        if mode != .speaking || time - mouthSetAt > 0.22 { shown = mode == .thinking ? .flat : .closed }
        UIAssets.drawMascot(in: rect, mouth: shown, blinking: time < blinkUntil)
    }

    private func drawBars(level: Float) {
        let barWidth: CGFloat = 4, gap: CGFloat = 5, padding: CGFloat = 8
        let heights = WaveformMath.barHeights(count: barCount, time: time, level: level)
        let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * gap
        var x = bounds.width - totalWidth - 16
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
        var x = bounds.width - totalWidth - 16
        for opacity in opacities {
            NSColor.white.withAlphaComponent(CGFloat(opacity)).setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: bounds.midY - diameter / 2, width: diameter, height: diameter)).fill()
            x += diameter + gap
        }
    }
}
