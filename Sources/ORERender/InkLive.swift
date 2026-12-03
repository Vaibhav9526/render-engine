import AppKit
import Metal
import QuartzCore
import OREScene

/// Draws one frame of an ink scene (and its 3D stage, if it has one) into a texture, for a live overlay. Transparent
/// background. The scene is fixed per compositor; build a new one when beats are added.
public final class InkLiveCompositor {
    private let ink: InkRenderer
    private let stage: StageRenderer?
    private let stageStart: Double
    private var stageTexture: MTLTexture?
    private let backdrop: InkBackdrop

    public init(scene: InkScene, scale: Float = 2, backdropLuminance: Float = 0.9) throws {
        let renderer = try InkRenderer(scene: scene, scale: scale)
        ink = renderer
        stageStart = scene.stageStart ?? 0
        stage = try scene.stage.map { try StageRenderer(scene: $0, device: renderer.deviceForLive) }
        backdrop = InkBackdrop(luminance: backdropLuminance)
    }

    public var device: MTLDevice { ink.deviceForLive }
    public var canvas: CGSize { CGSize(width: Double(ink.canvasForLive.x), height: Double(ink.canvasForLive.y)) }

    /// Encodes the frame into `target` (BGRA8) and presents `drawable` if given. Does not wait for the ink pass.
    public func draw(at time: Double, into target: MTLTexture, presenting drawable: CAMetalDrawable? = nil) throws {
        guard time.isFinite, let buffer = ink.commandQueue.makeCommandBuffer() else { return }
        var projections: [Int: CGPoint]?
        var stageTexture: MTLTexture?
        if let stage {
            let localTime = max(0, time - stageStart)
            if self.stageTexture?.width != target.width || self.stageTexture?.height != target.height {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: target.width, height: target.height, mipmapped: false)
                d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
                self.stageTexture = ink.deviceForLive.makeTexture(descriptor: d)
            }
            if let texture = self.stageTexture, let stageBuffer = stage.commandQueue.makeCommandBuffer() {
                try stage.encode(at: localTime, into: texture, on: stageBuffer)
                stageBuffer.commit()
                stageBuffer.waitUntilCompleted()
                stageTexture = texture
                projections = stage.projectedParts(at: localTime, canvas: canvas)
            }
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor()
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let stageTexture {
            ink.drawLayersForLive(.cards, at: time, on: encoder, backdrop: backdrop, projectedParts: nil)
            ink.drawBackdropForLive(stageTexture, on: encoder)
            ink.drawLayersForLive(.content, at: time, on: encoder, backdrop: backdrop, projectedParts: projections)
        } else {
            ink.encode(at: time, on: encoder, backdrop: backdrop)
        }
        encoder.endEncoding()
        if let drawable { buffer.present(drawable) }
        buffer.commit()
    }
}

extension InkRenderer {
    var deviceForLive: MTLDevice { device }
    var canvasForLive: InkPoint { canvas }
    func drawLayersForLive(_ layers: InkLayers, at time: Double, on encoder: MTLRenderCommandEncoder, backdrop: InkBackdrop,
                           projectedParts: [Int: CGPoint]?) {
        drawLayers(layers, at: time, on: encoder, backdrop: backdrop, projectedParts: projectedParts)
    }
    func drawBackdropForLive(_ texture: MTLTexture, on encoder: MTLRenderCommandEncoder) { drawBackdrop(texture, on: encoder) }
}

/// A transparent, click-through window over one display that shows a live ink scene. The caller supplies the scene clock
/// (seconds on the scene's own time axis) and replaces the scene as beats arrive.
public final class InkOverlayWindow {
    private let window: NSWindow
    private let layer = CAMetalLayer()
    private var compositor: InkLiveCompositor?
    private var link: CADisplayLink?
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
        link = view.displayLink(target: self, selector: #selector(tick))
        link?.isPaused = true
        link?.add(to: .main, forMode: .common)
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
        link?.isPaused = false
    }

    /// Replace the scene (new beats arrived). Keeps drawing the old one until the new one is built.
    public func setScene(_ scene: InkScene) throws {
        let next = try InkLiveCompositor(scene: scene, scale: 2)
        layer.device = next.device
        compositor = next
    }

    public func hide() {
        link?.isPaused = true
        window.orderOut(nil)
        compositor = nil
    }
}
