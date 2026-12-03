import AppKit
import Metal
import ORECursor
import QuartzCore

/// Transparent, click-through window that floats above everything and renders at display refresh.
public final class OverlayWindow {
    public let panel: NSPanel
    private let metalLayer = CAMetalLayer()
    private let renderer: Renderer
    private let clock: MediaClock
    private let view: NSView
    private var link: CADisplayLink?
    /// Session time zero on the shared clock; set when the scene starts.
    public var origin: Double = 0
    /// When set, a pen scratch plays as each stroke starts.
    public var sounds: SoundPlayer?
    private var lastTime = -Double.infinity
    private var submittedStops: Set<SIMD2<Int>> = []
    private var penDeparture: (id: SIMD2<Int>, point: CGPoint)?
    var guide: GuidingCursorWindow? {
        didSet { renderer.rendersTimelineCursor = guide == nil }
    }
    public private(set) var framesDrawn = 0
    public private(set) var framesSkipped = 0

    public init(screen: NSScreen, renderer: Renderer, clock: MediaClock, level: NSWindow.Level = .screenSaver) {
        self.renderer = renderer
        self.clock = clock
        panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = level
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer = metalLayer
        metalLayer.device = renderer.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = false
        metalLayer.maximumDrawableCount = 3
        metalLayer.displaySyncEnabled = true
        metalLayer.presentsWithTransaction = false
        metalLayer.contentsScale = screen.backingScaleFactor
        metalLayer.frame = view.bounds
        metalLayer.drawableSize = CGSize(width: screen.frame.width * screen.backingScaleFactor,
                                         height: screen.frame.height * screen.backingScaleFactor)
        panel.contentView = view
    }

    public func show() {
        panel.orderFrontRegardless()
        let l = view.displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    public func hide() {
        if ProcessInfo.processInfo.environment["ORE_STATS"] != nil {
            FileHandle.standardError.write(Data("overlay frames: drawn \(framesDrawn), skipped \(framesSkipped)\n".utf8))
        }
        link?.invalidate()
        link = nil
        guide?.trackPen(at: nil)
        panel.orderOut(nil)
    }

    @objc private func tick(_ l: CADisplayLink) {
        // Render for the moment this frame will be on screen, not the moment we are called.
        let time = l.targetTimestamp - origin
        if let guide { update(guide, at: time) }
        if let sounds {
            // Sound is heard now, ink is seen at targetTimestamp: delay the sound by the same amount.
            let tl = renderer.timeline
            if !tl.flightsDeparting(after: lastTime, through: time).isEmpty { sounds.play(.cursorWhoosh) }
            for m in tl.marksStarting(after: lastTime, through: time) {
                switch tl.scene.beats[m.beat].marks[m.mark].do {
                case "card": sounds.play(.cardAppear)
                case "stage3d": sounds.play(.buildPop)
                case "point", "pose", "move", "spin", "bob", "orbit", "path", "pulse", "camera", "tick3d", "label3d": break
                default: if m.duration > 0.12 { sounds.penScratch(duration: m.duration * 0.9) }
                }
            }
        }
        lastTime = time
        let scale = Float(metalLayer.contentsScale)
        // Nothing changed since the last frame: keep what is on screen and spare the GPU, the compositor and the battery.
        if renderer.canSkipFrame(at: time, scale: scale) { framesSkipped += 1; return }
        guard let drawable = metalLayer.nextDrawable() else { return }
        let size = metalLayer.bounds.size
        guard let cb = renderer.encodeFrame(target: drawable.texture, viewSize: Point(Float(size.width), Float(size.height)),
                                            scale: scale, time: time) else { return }
        cb.present(drawable)
        cb.commit()
        framesDrawn += 1
    }

    private func screenPoint(_ point: Point) -> CGPoint {
        let local = point + renderer.offset
        return CGPoint(x: panel.frame.minX + CGFloat(local.x), y: panel.frame.maxY - CGFloat(local.y))
    }

    private func update(_ guide: GuidingCursorWindow, at time: Double) {
        let timeline = renderer.timeline
        for stop in timeline.guideStops(through: time, excluding: submittedStops) {
            submittedStops.insert(stop.id)
            guide.guide(to: screenPoint(stop.destination), label: stop.label)
        }
        guard let cursor = timeline.cursorState(at: time),
              timeline.scene.beats[cursor.beat].marks[cursor.mark].do != "point" else {
            guide.trackPen(at: nil)
            return
        }
        switch cursor.phase {
        case .flying(let progress):
            let id = SIMD2(cursor.beat, cursor.mark)
            if penDeparture?.id != id { penDeparture = (id, guide.position) }
            let destination = screenPoint(renderer.inkPosition(cursor, progress: 0))
            let flight = GuideFlight(from: penDeparture?.point ?? guide.position, to: destination)
            let pose = flight.pose(at: progress * flight.duration)
            guide.trackPen(at: pose.position, scale: pose.scale, angle: pose.travelAngle, stretch: pose.stretch)
        case .drawing(let progress):
            let tip = screenPoint(renderer.inkPosition(cursor, progress: progress))
            guide.trackPen(at: tip)
        case .resting:
            let mark = timeline.plans[cursor.beat][cursor.mark]
            let tip = time < mark.start + mark.duration + 0.10 ? screenPoint(renderer.inkPosition(cursor, progress: 1)) : nil
            guide.trackPen(at: tip)
        }
    }
}
