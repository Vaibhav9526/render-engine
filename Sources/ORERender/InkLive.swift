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
    private let sheet: CGRect
    private let whiteSheet: Bool
    private var stageTextures: [MTLTexture] = []
    private var stageFrame = 0
    private let stageEvent: MTLSharedEvent?
    private var eventValue: UInt64 = 0
    private let backdrop: InkBackdrop

    public init(scene: InkScene, scale: Float = 2, backdropLuminance: Float = 0.9) throws {
        let renderer = try InkRenderer(scene: scene, scale: scale)
        ink = renderer
        stageStart = scene.stageStart ?? 0
        whiteSheet = scene.stageRect != nil
        sheet = scene.stageRect ?? CGRect(x: 0, y: 0, width: scene.width, height: scene.height)
        stage = try scene.stage.map { try StageRenderer(scene: $0, device: renderer.deviceForLive) }
        backdrop = InkBackdrop(luminance: backdropLuminance)
        stageEvent = scene.stage == nil ? nil : renderer.deviceForLive.makeSharedEvent()
    }

    public var device: MTLDevice { ink.deviceForLive }
    public var canvas: CGSize { CGSize(width: Double(ink.canvasForLive.x), height: Double(ink.canvasForLive.y)) }

    /// Encodes the frame into `target` (BGRA8) and presents `drawable` if given. Does not wait for the ink pass.
    public func draw(at time: Double, into target: MTLTexture, presenting drawable: CAMetalDrawable? = nil) throws {
        guard time.isFinite, let buffer = ink.commandQueue.makeCommandBuffer() else { return }
        var projections: [Int: CGPoint]?
        var stageTexture: MTLTexture?
        if let stage, let stageEvent, time >= stageStart {
            let localTime = max(0, time - stageStart)
            // Two stage textures alternate, so the next frame's 3D pass never overwrites one the ink pass is still reading.
            let sheetW = Int(sheet.width) * 2, sheetH = Int(sheet.height) * 2
            if stageTextures.first?.width != sheetW || stageTextures.first?.height != sheetH {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: sheetW, height: sheetH, mipmapped: false)
                d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
                stageTextures = (0..<2).compactMap { _ in ink.deviceForLive.makeTexture(descriptor: d) }
            }
            if stageTextures.count == 2, let stageBuffer = stage.commandQueue.makeCommandBuffer() {
                let texture = stageTextures[stageFrame % 2]
                stageFrame += 1
                try stage.encode(at: localTime, into: texture, on: stageBuffer,
                                 background: whiteSheet ? MTLClearColor(red: 1, green: 1, blue: 1, alpha: 1) : nil)
                // The ink pass waits for the 3D pass on the GPU, so the main thread never blocks on it.
                eventValue += 1
                stageBuffer.encodeSignalEvent(stageEvent, value: eventValue)
                stageBuffer.commit()
                buffer.encodeWaitForEvent(stageEvent, value: eventValue)
                stageTexture = texture
                projections = stage.projectedParts(at: localTime, canvas: sheet.size)
                    .mapValues { CGPoint(x: $0.x + sheet.minX, y: $0.y + sheet.minY) }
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
            ink.drawImageForLive(stageTexture, in: sheet, on: encoder)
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
    func drawImageForLive(_ texture: MTLTexture, in rect: CGRect, on encoder: MTLRenderCommandEncoder) { drawImage(texture, in: rect, on: encoder) }
    func drawBackdropForLive(_ texture: MTLTexture, on encoder: MTLRenderCommandEncoder) { drawBackdrop(texture, on: encoder) }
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

    public enum DismissStyle { case peel, rub }

    /// Clears the drawing with an animation, then hides the window. `peel`: lifts off like a sticky note (Escape). `rub`:
    /// a quick wipe, like rubbing a board clean (a new question replaces the drawing).
    public func dismiss(_ style: DismissStyle, completion: @escaping () -> Void) {
        // Rotate about the bottom-left corner, like a note peeled from its corner.
        layer.anchorPoint = .zero
        layer.position = .zero
        let duration: CFTimeInterval = style == .peel ? 0.5 : 0.32
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.hide(); completion() }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1; fade.toValue = 0
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        var animations: [CAAnimation] = [fade]
        if style == .peel {
            let lift = CABasicAnimation(keyPath: "transform.rotation.z")
            lift.fromValue = 0; lift.toValue = 0.24
            let slide = CABasicAnimation(keyPath: "transform.translation")
            slide.fromValue = NSValue(size: .zero); slide.toValue = NSValue(size: NSSize(width: 70, height: 90))
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1; shrink.toValue = 0.97
            for a in [lift, slide, shrink] { a.duration = duration; a.timingFunction = CAMediaTimingFunction(name: .easeIn); animations.append(a) }
        } else {
            let wipe = CAKeyframeAnimation(keyPath: "transform.translation.x")
            wipe.values = [0, -36, 36, -18, 0]
            wipe.keyTimes = [0, 0.25, 0.55, 0.8, 1]
            wipe.duration = duration
            animations.append(wipe)
        }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = duration
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        layer.add(group, forKey: "dismiss")
        layer.opacity = 0
        CATransaction.commit()
    }

    public func hide() {
        link?.invalidate()
        link = nil
        window.orderOut(nil)
        compositor = nil
    }
}
