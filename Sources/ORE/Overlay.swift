import AppKit
import Metal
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
        link?.invalidate()
        link = nil
        panel.orderOut(nil)
    }

    @objc private func tick(_ l: CADisplayLink) {
        // Render for the moment this frame will be on screen, not the moment we are called.
        let time = l.targetTimestamp - origin
        if let sounds {
            // Sound is heard now, ink is seen at targetTimestamp: delay the sound by the same amount.
            for m in renderer.timeline.marksStarting(after: lastTime, through: time) where m.duration > 0.12 {
                sounds.penScratch(duration: m.duration * 0.9)
            }
        }
        lastTime = time
        guard let drawable = metalLayer.nextDrawable() else { return }
        let size = metalLayer.bounds.size
        let scale = Float(metalLayer.contentsScale)
        guard let cb = renderer.encodeFrame(target: drawable.texture, viewSize: Point(Float(size.width), Float(size.height)),
                                            scale: scale, time: time) else { return }
        cb.present(drawable)
        cb.commit()
    }
}
