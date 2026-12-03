import AppKit
import QuartzCore

/// A click-through companion. The system continues to draw and own the real pointer.
public final class GuidingCursorWindow {
    public enum Activity { case idle, listening, thinking, speaking }

    private enum Phase {
        case following
        case outbound(GuideFlight, start: TimeInterval, label: GuideLabel)
        case pointing(GuideLabel, start: TimeInterval)
        case returning(GuideFlight, start: TimeInterval, mouseAnchor: CGPoint)
    }

    public var activity = Activity.idle {
        didSet { if activity != .speaking { spokenWord = "" } }
    }
    public var audioLevel: Float = 0
    public var spokenWord = ""
    public private(set) var position = CGPoint.zero

    private let panel: NSPanel
    private let view = CompanionView(frame: NSRect(x: 0, y: 0, width: 260, height: 76))
    private var timer: Timer?
    private var phase = Phase.following
    private var queue: [(point: CGPoint, label: GuideLabel)] = []
    private var pen: (point: CGPoint, scale: CGFloat, angle: CGFloat, stretch: CGFloat)?
    private var wasTrackingPen = false
    private var onIdle: (() -> Void)?
    private var bodySpring = GuideSpring(position: .zero, rate: 22)
    private var bubbleSpring = GuideSpring(position: .zero, rate: 12)
    private var lastUpdate: TimeInterval = 0
    private var dwellAnchor = CGPoint.zero
    private var dwellStart: TimeInterval = 0

    public init() {
        panel = NSPanel(contentRect: view.bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = view
    }

    deinit { timer?.invalidate() }

    public func show() {
        guard timer == nil else { return }
        let mouse = NSEvent.mouseLocation
        position = GuideFlight.follow(near: mouse)
        bodySpring = GuideSpring(position: position, rate: 22)
        bubbleSpring = GuideSpring(position: position, rate: 12)
        lastUpdate = CACurrentMediaTime()
        dwellAnchor = mouse
        dwellStart = lastUpdate
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.update() }
        timer.tolerance = 0.002
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        update()
    }

    public func hide() {
        timer?.invalidate()
        timer = nil
        reset()
        panel.orderOut(nil)
    }

    public func reset() {
        queue.removeAll()
        pen = nil
        wasTrackingPen = false
        onIdle = nil
        phase = .following
        bodySpring = GuideSpring(position: position, rate: 22)
    }

    public func whenIdle(_ completion: @escaping () -> Void) {
        if case .following = phase, queue.isEmpty, pen == nil, !wasTrackingPen {
            completion()
        } else {
            onIdle = completion
        }
    }

    public func guide(to point: CGPoint, label: String?) {
        guard point.x.isFinite, point.y.isFinite else { return }
        queue.append((point, GuideLabel(label ?? "")))
    }

    /// The drawing host supplies the exact pen position when ink is in progress.
    public func trackPen(at point: CGPoint?, scale: CGFloat = 1, angle: CGFloat = 0, stretch: CGFloat = 0) {
        pen = point.map { ($0, scale, angle, stretch) }
    }

    private func advance(at time: TimeInterval, mouse: CGPoint) {
        if !queue.isEmpty {
            let target = queue.removeFirst()
            phase = .outbound(GuideFlight(from: position, to: GuideFlight.landing(near: target.point)),
                              start: time, label: target.label)
        } else if pen != nil {
            phase = .following
        } else {
            phase = .returning(GuideFlight(from: position, to: GuideFlight.follow(near: mouse)),
                               start: time, mouseAnchor: mouse)
        }
    }

    private func update() {
        let now = CACurrentMediaTime()
        let elapsed = now - lastUpdate
        lastUpdate = now
        let mouse = NSEvent.mouseLocation
        var appearance = CompanionAppearance()
        appearance.activity = activity
        appearance.audioLevel = CGFloat(min(max(audioLevel, 0), 1))
        appearance.time = now
        if activity == .speaking, !spokenWord.isEmpty {
            appearance.text = String(spokenWord.prefix(28))
            appearance.opacity = 1
        }

        switch phase {
        case .following:
            if !queue.isEmpty {
                wasTrackingPen = false
                advance(at: now, mouse: mouse)
            } else if let pen {
                wasTrackingPen = true
                position = pen.point
                (appearance.scale, appearance.angle, appearance.stretch) = (pen.scale, pen.angle, pen.stretch)
            } else if wasTrackingPen {
                wasTrackingPen = false
                advance(at: now, mouse: mouse)
            } else {
                bodySpring.step(toward: GuideFlight.follow(near: mouse), elapsed: elapsed)
                position = bodySpring.position
                if let completion = onIdle {
                    onIdle = nil
                    completion()
                    guard timer != nil else { return }
                }
                if hypot(mouse.x - dwellAnchor.x, mouse.y - dwellAnchor.y) > 2 {
                    dwellAnchor = mouse
                    dwellStart = now
                }
                let dwell = now - dwellStart
                if activity == .idle, dwell < GuideLabel.holdDuration {
                    appearance.dwell = dwell / GuideLabel.holdDuration
                }
            }
        case let .outbound(flight, start, label):
            apply(flight.pose(at: now - start), to: &appearance)
            if now - start >= flight.duration { phase = .pointing(label, start: now) }
        case let .pointing(label, start):
            let duration = now - start
            (appearance.text, appearance.opacity) = label.presentation(at: duration)
            appearance.dwell = min(duration / GuideLabel.holdDuration, 1)
            // The ring responds to the guide's arrival, without observing or synthesizing a click.
            appearance.pulse = duration < 0.5 ? duration / 0.5 : nil
            if duration >= label.duration { advance(at: now, mouse: mouse) }
        case let .returning(flight, start, anchor):
            let cancelled = GuideFlight.shouldCancelReturn(from: anchor, to: mouse)
            if cancelled || now - start >= flight.duration {
                position = cancelled ? GuideFlight.follow(near: mouse) : flight.to
                bodySpring = GuideSpring(position: position, rate: 22)
                phase = .following
            } else {
                apply(flight.pose(at: now - start), to: &appearance)
            }
        }
        bubbleSpring.step(toward: position, elapsed: elapsed)
        showPose(appearance)
    }

    private func apply(_ pose: GuideFlight.Pose, to appearance: inout CompanionAppearance) {
        position = pose.position
        (appearance.scale, appearance.angle, appearance.stretch) = (pose.scale, pose.travelAngle, pose.stretch)
    }

    private func showPose(_ appearance: CompanionAppearance) {
        let displays = NSScreen.screens
        guard let display = displays.first(where: { $0.frame.contains(position) })?.frame
                ?? displays.first(where: { $0.frame.insetBy(dx: -45, dy: -40).contains(position) })?.frame else {
            if panel.isVisible { panel.orderOut(nil) }
            return
        }
        let width = view.bounds.width, height = view.bounds.height
        let x = min(max(position.x - 26, display.minX), max(display.minX, display.maxX - width))
        let y = min(max(position.y - 32, display.minY), max(display.minY, display.maxY - height))
        let current = panel.frame.origin
        if hypot(current.x - x, current.y - y) > 0.25 { panel.setFrameOrigin(CGPoint(x: x, y: y)) }

        let frame = panel.frame
        func local(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y)
        }
        var appearance = appearance
        let clippedTip = CGPoint(x: min(max(position.x, display.minX + 3), display.maxX - 15),
                                 y: min(max(position.y, display.minY + 15), display.maxY - 3))
        appearance.tip = local(clippedTip)
        appearance.bubbleTip = local(bubbleSpring.position)
        view.update(appearance)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

private struct CompanionAppearance: Equatable {
    var activity = GuidingCursorWindow.Activity.idle
    var tip = CGPoint.zero
    var bubbleTip = CGPoint.zero
    var scale = CGFloat(1)
    var angle = CGFloat(0)
    var stretch = CGFloat(0)
    var dwell = CGFloat(0)
    var pulse: CGFloat?
    var time = TimeInterval(0)
    var audioLevel = CGFloat(0)
    var text = ""
    var opacity = CGFloat(0)
}

private final class CompanionView: NSView {
    private var pose = CompanionAppearance()
    private let blue = NSColor(srgbRed: 0.19, green: 0.47, blue: 0.97, alpha: 1)
    private let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(_ appearance: CompanionAppearance) {
        var appearance = appearance
        if appearance.activity != .listening && appearance.activity != .thinking { appearance.time = 0 }
        if appearance.text.isEmpty { appearance.bubbleTip = .zero }
        guard appearance != pose else { return }
        pose = appearance
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(dirtyRect)
        drawRings(in: context)
        drawBody(in: context)
        drawBubble()
    }

    private func drawRings(in context: CGContext) {
        guard pose.dwell > 0 || pose.pulse != nil else { return }
        let center = CGPoint(x: pose.tip.x + 5, y: pose.tip.y + 6)
        context.setLineWidth(1.3)
        if let pulse = pose.pulse {
            let radius = 7 + 12 * pulse
            context.setStrokeColor(blue.withAlphaComponent(0.7 * (1 - pulse)).cgColor)
            context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        }
        if pose.dwell > 0 {
            context.setStrokeColor(blue.withAlphaComponent(0.58).cgColor)
            context.addArc(center: center, radius: 10, startAngle: -.pi / 2,
                           endAngle: -.pi / 2 + 2 * .pi * pose.dwell, clockwise: false)
            context.strokePath()
        }
    }

    private func drawBody(in context: CGContext) {
        context.saveGState()
        context.translateBy(x: pose.tip.x, y: pose.tip.y)
        context.scaleBy(x: pose.scale, y: pose.scale)
        context.setShadow(offset: .zero, blur: 5, color: blue.withAlphaComponent(0.72).cgColor)
        context.setFillColor(blue.withAlphaComponent(0.92).cgColor)
        switch pose.activity {
        case .listening:
            for index in 0..<4 {
                let height = 4 + 12 * pose.audioLevel * (0.6 + 0.4 * sin(pose.time * 18 + Double(index)))
                let bar = CGRect(x: Double(index) * 4, y: 7 - height / 2, width: 2.5, height: height)
                context.addPath(CGPath(roundedRect: bar, cornerWidth: 1.25, cornerHeight: 1.25, transform: nil))
            }
            context.fillPath()
        case .thinking:
            for index in 0..<3 {
                let rise = max(0, sin(pose.time * 7 - Double(index) * 0.8)) * 3.5
                context.fillEllipse(in: CGRect(x: Double(index) * 5.5, y: 5 - rise, width: 4, height: 4))
            }
        case .idle, .speaking:
            let mix = pose.stretch
            context.setAlpha(1 - mix)
            context.move(to: .zero)
            context.addLine(to: CGPoint(x: 5, y: 13))
            context.addLine(to: CGPoint(x: 13, y: 7))
            context.closePath()
            context.fillPath()
            if mix > 0 {
                context.setAlpha(mix)
                context.rotate(by: -pose.angle)
                let body = CGRect(x: -7, y: -3 * (1 - 0.2 * mix), width: 15 * (1 + 0.3 * mix), height: 6 * (1 - 0.2 * mix))
                context.addPath(CGPath(roundedRect: body, cornerWidth: 3, cornerHeight: body.height / 2, transform: nil))
                context.fillPath()
            }
        }
        context.restoreGState()
    }

    private func drawBubble() {
        guard !pose.text.isEmpty, pose.opacity > 0 else { return }
        let text = NSAttributedString(string: pose.text, attributes: [.font: font,
            .foregroundColor: NSColor(srgbRed: 0.07, green: 0.21, blue: 0.32, alpha: pose.opacity)])
        let width = min(ceil(text.size().width) + 16, bounds.width - 8)
        let right = pose.bubbleTip.x + 18
        let preferredX = right + width + 4 <= bounds.width ? right : pose.bubbleTip.x - width - 7
        let x = min(max(preferredX, 4), bounds.width - width - 4)
        let y = min(max(pose.bubbleTip.y + 4, 3), bounds.height - 25)
        let bubble = NSRect(x: x, y: y, width: width, height: 22)
        NSColor(srgbRed: 0.72, green: 0.91, blue: 0.98, alpha: 0.96 * pose.opacity).setFill()
        NSBezierPath(roundedRect: bubble, xRadius: 8, yRadius: 8).fill()
        text.draw(with: bubble.insetBy(dx: 8, dy: 3), options: [.truncatesLastVisibleLine])
    }
}
