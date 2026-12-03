import AppKit
import Metal
import QuartzCore
import OREScene

/// Draws one frame of an ink scene (and its 3D stage, if it has one) into a texture, for a live overlay. Transparent
/// background. The scene is fixed per compositor; build a new one when beats are added.
public final class InkLiveCompositor {
    private let ink: InkRenderer
    private let backdrop: InkBackdrop

    public init(scene: InkScene, scale: Float = 2, backdropLuminance: Float = 0.9) throws {
        ink = try InkRenderer(scene: scene, scale: scale)
        backdrop = InkBackdrop(luminance: backdropLuminance)
    }

    public var device: MTLDevice { ink.device }
    public var canvas: CGSize { CGSize(width: Double(ink.canvas.x), height: Double(ink.canvas.y)) }

    /// Encodes the frame into `target` (BGRA8) and presents `drawable` if given. Does not wait for the ink pass.
    public func draw(at time: Double, into target: MTLTexture, presenting drawable: CAMetalDrawable? = nil) throws {
        guard time.isFinite, let buffer = ink.commandQueue.makeCommandBuffer() else { return }
        try ink.encodeFrame(at: time, into: target, on: buffer, backdrop: backdrop)
        if let drawable { buffer.present(drawable) }
        buffer.commit()
    }
}

/// A transparent, click-through window over one display that shows a live ink scene. The caller supplies the scene clock
/// (seconds on the scene's own time axis) and replaces the scene as beats arrive.
public final class InkOverlayWindow {
    private let window: NSWindow
    private let layer = CAMetalLayer()
    private var compositor: InkLiveCompositor?
    private var link: CADisplayLink?
    private var view: NSView?
    private var clock: () -> Double = { 0 }
    public private(set) var lastError: String?
    public var frameCount = 0

    public init(screen: NSScreen = NSScreen.main ?? NSScreen.screens[0]) {
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        layer.pixelFormat = .bgra8Unorm
        layer.isOpaque = false
        layer.framebufferOnly = false
        layer.contentsScale = screen.backingScaleFactor
        layer.frame = view.bounds
        layer.drawableSize = CGSize(width: screen.frame.width * screen.backingScaleFactor, height: screen.frame.height * screen.backingScaleFactor)
        view.layer?.addSublayer(layer)
        window.contentView = view
        self.view = view
    }

    @objc private func tick() {
        guard let compositor, let drawable = layer.nextDrawable() else { return }
        do { try compositor.draw(at: clock(), into: drawable.texture, presenting: drawable); frameCount += 1 }
        catch { lastError = "\(error)" }
    }

    /// Show the window and start drawing; `clock` returns the current time on the scene's time axis.
    public func show(clock: @escaping () -> Double) {
        self.clock = clock
        layer.device = MTLCreateSystemDefaultDevice()
        window.orderFrontRegardless()
        if link == nil {
            // The display link retains its target, so it is created only while shown and invalidated in hide().
            link = view?.displayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }
        link?.isPaused = false
    }

    /// Replace the scene (new beats arrived). Keeps drawing the old one until the new one is built.
    public func setScene(_ scene: InkScene) throws {
        let next = try InkLiveCompositor(scene: scene, scale: 2)
        layer.device = next.device
        compositor = next
    }

    deinit { link?.invalidate() }

    public func hide() {
        link?.invalidate()
        link = nil
        window.orderOut(nil)
        compositor = nil
    }
}
