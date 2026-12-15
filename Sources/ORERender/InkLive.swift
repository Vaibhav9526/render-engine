import AppKit
import CoreImage
import Metal
import QuartzCore
import OREScene

/// One layout per live answer. A new beat can add ink without moving the surface under it.
struct LiveSheet {
    private var viewport: CGRect?
    private var backing: String?
    private var paper: Mark?

    mutating func placeStage(in scene: inout InkScene) {
        guard var stage = scene.stage, stage.frameless == true, stage.rect != nil else { return }
        if viewport == nil {
            let size = CGSize(width: scene.width, height: scene.height)
            // Reserve both dimensions before we know whether the finished object is tall or wide.
            var rect = CGRect(x: size.width * (StageBuilder.centerX - 0.3), y: size.height * 0.17,
                              width: size.width * 0.6, height: size.height * 0.66).integral
            if StageBuilder.centerX == 0.5, let tiles = StageBuilder.backdropTiles {
                rect = StageBuilder.calmest(rect, tiles: tiles, canvas: size)
            }
            viewport = rect
            backing = ModelTone.backing(parts: stage.parts, backdrop: StageBuilder.backdropLuminance,
                                        tiles: StageBuilder.backdropTiles, under: rect, canvas: size) ?? stage.backing
        }
        stage.rect = viewport
        scene.stageRect = viewport
        stage.backing = backing
        scene.stage = stage
    }

    mutating func sketchPage(_ candidate: Mark?, canvas: CGSize) -> Mark? {
        if paper == nil, var page = candidate, let bounds = page.rect {
            let screen = CGRect(origin: .zero, size: canvas)
            let reserved = screen.insetBy(dx: canvas.width * 0.10, dy: canvas.height * 0.09)
            page.rect = reserved.union(bounds).intersection(screen.insetBy(dx: 6, dy: 6)).integral
            paper = page
        }
        return paper
    }
}

/// Draws one frame of an ink scene (and its 3D stage, if it has one) into a texture, for a live overlay. Transparent
/// background. The scene is fixed per compositor; build a new one when beats are added.
public final class InkLiveCompositor {
    private let ink: InkRenderer
    var penRoutes: [Int: [CGPoint]] { ink.penRoutes }
    private let backdrop: InkBackdrop

    /// `backdropImage` (the screenshot) lets each label pick its ink from the pixels under it; without it one luminance is used.
    public init(scene: InkScene, scale: Float = 2, backdropLuminance: Float = 0.9, backdropImage: CGImage? = nil,
                previous: InkLiveCompositor? = nil) throws {
        let prior = previous?.canvas == CGSize(width: scene.width, height: scene.height) ? previous?.ink.liveSheet : nil
        ink = try InkRenderer(scene: scene, device: MTLCreateSystemDefaultDevice(), scale: scale, liveSheet: prior ?? LiveSheet())
        backdrop = backdropImage.flatMap(InkBackdrop.init(image:)) ?? InkBackdrop(luminance: backdropLuminance)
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
    var commandQueue: MTLCommandQueue { ink.commandQueue }

    /// Blocks until every frame submitted so far has finished on the GPU (for benchmarks).
    public func waitIdle() {
        guard let buffer = ink.commandQueue.makeCommandBuffer() else { return }
        buffer.commit()
        buffer.waitUntilCompleted()
    }

    public func labelDebug(at time: Double) -> [LabelDebug] { ink.labelDebug(at: time) }
    public func partPoints(at time: Double) -> [Int: CGPoint] { ink.partPoints(at: time) }
    public func setStageClock(_ map: ((Double) -> Double)?) { ink.stageClockOverride = map }
    public func setStageView(_ view: StageUserView) { ink.setStageView(view) }
    public func stageInteractionRect(at time: Double) -> CGRect? { ink.stageInteractionRect(at: time) }
    public func stageClock(at time: Double) -> Double { ink.stageClock(at: time) }

    func capture(at time: Double, scale: Int) throws -> (MTLCommandBuffer, InkFrameReadback) {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
            width: Int(canvas.width) * scale, height: Int(canvas.height) * scale, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor),
              let buffer = commandQueue.makeCommandBuffer() else { throw InkError("Could not snapshot the overlay") }
        try ink.encodeFrame(at: time, into: texture, on: buffer, backdrop: backdrop)
        return (buffer, try InkFrameReadback(copying: texture, on: buffer))
    }

}

/// A transparent, click-through window over one display that shows a live ink scene. The caller supplies the scene clock
/// (seconds on the scene's own time axis) and replaces the scene as beats arrive.
public final class InkOverlayWindow {
    private let window: NSWindow
    private let layer = CAMetalLayer()
    private var compositor: InkLiveCompositor?
    public var penRoutes: [Int: [CGPoint]] { compositor?.penRoutes ?? [:] }
    private var link: CADisplayLink?
    private var view: StageInputView?
    private var orbit = OrbitControl()
    private let screenSize: CGSize
    private var clock: () -> Double = { 0 }
    /// See InkRenderer.stageClockOverride.
    public var stageClock: ((Double) -> Double)?
    private var presentedTime: Double?
    private var pendingDismissal: UUID?
    private var dismissalCompletions: [() -> Void] = []
    private var animation: (effect: InkDismissal, style: DismissStyle, start: CFTimeInterval)?
    public private(set) var lastError: String?
    public var frameCount = 0

    public init(screen: NSScreen = NSScreen.main ?? NSScreen.screens[0]) {
        screenSize = screen.frame.size
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        let view = StageInputView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.onBegin = { [weak self] in self?.orbit.beginDrag(now: CACurrentMediaTime()) }
        view.onDrag = { [weak self] yaw, pitch in self?.orbit.drag(yaw: yaw, pitch: pitch, now: CACurrentMediaTime()) }
        view.onEnd = { [weak self] in self?.orbit.endDrag(now: CACurrentMediaTime()) }
        view.onZoom = { [weak self] factor in self?.orbit.zoom(by: factor, now: CACurrentMediaTime()) }
        view.onReset = { [weak self] in self?.orbit.reset(now: CACurrentMediaTime()) }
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
        if let animation {
            let duration = animation.style == .peel ? 0.70 : 0.32
            let progress = (CACurrentMediaTime() - animation.start) / duration
            if progress >= 1 { hide(); return }
            guard let drawable = layer.nextDrawable(), let buffer = compositor?.commandQueue.makeCommandBuffer()
            else { return }
            let texture = drawable.texture
            let image = animation.effect.frame(progress, style: animation.style).transformed(by: CGAffineTransform(
                scaleX: Double(texture.width) / animation.effect.extent.width,
                y: Double(texture.height) / animation.effect.extent.height))
            animation.effect.context.render(image, to: texture, commandBuffer: buffer,
                bounds: CGRect(x: 0, y: 0, width: texture.width, height: texture.height),
                colorSpace: InkFrameReadback.colors)
            buffer.present(drawable)
            buffer.commit()
            return
        }
        guard pendingDismissal == nil, let compositor, let drawable = layer.nextDrawable() else { return }
        do {
            let began = CACurrentMediaTime()
            let time = clock()
            updateInteraction(compositor, time: time)
            compositor.setStageClock(stageClock)
            try compositor.draw(at: time, into: drawable.texture, presenting: drawable)
            let spent = CACurrentMediaTime() - began
            if spent > 0.02 { FileHandle.standardError.write(Data(String(format: "ink: slow frame %.0f ms at %.1f\n", spent * 1000, time).utf8)) }
            presentedTime = time
            frameCount += 1
        } catch { lastError = "\(error)" }
    }

    /// Mouse events are taken only while the pointer is over the 3D card (or a drag that began there is still going); every
    /// other point of the window stays click-through. Then the orbit state for this frame goes to the stage.
    private func updateInteraction(_ compositor: InkLiveCompositor, time: Double) {
        let now = CACurrentMediaTime()
        let card = compositor.stageInteractionRect(at: time)
        let mouse = NSEvent.mouseLocation
        let local = CGPoint(x: mouse.x - window.frame.minX, y: mouse.y - window.frame.minY)
        let over = OrbitHitTest.accepts(mouse: local, card: card, canvas: compositor.canvas, window: screenSize)
        let wantsEvents = over || orbit.isDragging
        if window.ignoresMouseEvents == wantsEvents { window.ignoresMouseEvents = !wantsEvents }
        guard card != nil else { return }
        compositor.setStageView(orbit.update(now: now, stageTime: compositor.stageClock(at: time)))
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
    /// The measured brightness of the screen under the drawing, when known. It beats the system appearance, which says nothing about
    /// the window the person is working in.
    public var backdropLuminance: Float?
    /// The screenshot under the drawing (small is fine), for per-label ink.
    public var backdropImage: CGImage?

    /// Where the scene's labels are at `time` (text box, leader), for the guide cursor to follow while one is written.
    public func labelDebug(at time: Double) -> [LabelDebug] { compositor?.labelDebug(at: time) ?? [] }
    public func partPoints(at time: Double) -> [Int: CGPoint] { compositor?.partPoints(at: time) ?? [:] }

    public func setScene(_ scene: InkScene) throws {
        let dark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let next = try InkLiveCompositor(scene: scene, scale: 2, backdropLuminance: backdropLuminance ?? (dark ? 0.15 : 0.9),
                                          backdropImage: backdropImage, previous: compositor)
        layer.device = next.device
        compositor = next
    }

    deinit { link?.invalidate() }

    public enum DismissStyle { case peel, rub }

    /// Freezes the current drawing and drives the peel or wipe in this same click-through window.
    public func dismiss(_ style: DismissStyle, completion: @escaping () -> Void) {
        dismissalCompletions.append(completion)
        window.ignoresMouseEvents = true
        guard pendingDismissal == nil else { return }
        guard let compositor, window.isVisible, let time = presentedTime else { hide(); return }
        let token = UUID()
        pendingDismissal = token
        do {
            let (buffer, frame) = try compositor.capture(at: time, scale: 2)
            let device = compositor.device
            buffer.addCompletedHandler { [weak self] buffer in
                let result = Result { () throws -> InkDismissal in
                    if let error = buffer.error { throw error }
                    return try InkDismissal(readback: frame, device: device)
                }
                DispatchQueue.main.async {
                    guard let self, self.pendingDismissal == token else { return }
                    switch result {
                    case .success(let effect):
                        self.animation = (effect, style, CACurrentMediaTime())
                    case .failure(let error):
                        self.lastError = error.localizedDescription
                        self.hide()
                    }
                }
            }
            buffer.commit()
        } catch {
            lastError = error.localizedDescription
            hide()
        }
    }

    public func hide() {
        link?.invalidate()
        link = nil
        window.ignoresMouseEvents = true
        orbit = OrbitControl()
        window.orderOut(nil)
        compositor = nil
        presentedTime = nil
        pendingDismissal = nil
        animation = nil
        let completions = dismissalCompletions
        dismissalCompletions.removeAll()
        completions.forEach { $0() }
    }
}
