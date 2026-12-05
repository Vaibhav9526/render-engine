import AppKit
import Metal
import OREScene
import simd

struct StageError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// A prepared figure. Reuse one renderer across frames to cache meshes, room probes and pass textures.
public final class StageRenderer {
    private let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    private let stage: StudioStage
    private let studio: StudioRenderer
    private let width: Int
    private let height: Int
    private var sampleTarget: MTLTexture?

    public convenience init(scene: StageScene, device: MTLDevice? = MTLCreateSystemDefaultDevice()) throws {
        guard let device, let queue = device.makeCommandQueue() else { throw StageError("Metal is unavailable") }
        try self.init(scene: scene, queue: queue)
    }

    init(scene: StageScene, queue: MTLCommandQueue) throws {
        let width = scene.width ?? 800
        let height = scene.height ?? 600
        guard (1...2048).contains(width), (1...2048).contains(height) else {
            throw StageError("3D canvas width and height must be within 1...2048")
        }
        let device = queue.device
        self.device = device
        self.commandQueue = queue
        self.width = width
        self.height = height
        stage = try StudioStage(scene: scene, device: device)
        studio = try StudioRenderer(device: device)
        try studio.prepare(on: queue)
    }

    var projectedAspect: CGFloat { stage.projectedAspect }

    /// The mouse offset of the camera (orbit, pitch, zoom). Set it once per frame before encoding; the label anchors read the same
    /// value, so labels follow the camera the person chose.
    public var userView: StageUserView {
        get { stage.userView }
        set { stage.userView = newValue }
    }

    /// Offsets in seconds that sample one whole camera cycle (a turntable turn or a cutaway sway); `[0]` when the camera holds still.
    func stageSweepTimes(count: Int) -> [Float] { stage.framing.sweepTimes(count: count) }

    /// The posed frame for label anchoring (see LabelAnchors.swift).
    func labelFrame(at time: Double, canvas: CGSize, user: StageUserView? = nil) -> StudioFrame? {
        guard time.isFinite, Float(time).isFinite, (1...8192).contains(canvas.width), (1...8192).contains(canvas.height) else { return nil }
        return stage.frame(at: max(0, Float(time)), viewport: StudioViewport(width: Int(canvas.width), height: Int(canvas.height)), user: user)
    }

    /// Screen anchors in top-left canvas points, omitting parts that have yet
    /// to appear. IDs are one-based indices in the source stage.
    public func projectedParts(at time: Double, canvas: CGSize) -> [Int: CGPoint] {
        guard time.isFinite, Float(time).isFinite else { return [:] }
        guard (1...8192).contains(canvas.width), (1...8192).contains(canvas.height) else { return [:] }
        let viewport = StudioViewport(width: Int(canvas.width), height: Int(canvas.height))
        let frame = stage.frame(at: max(0, Float(time)), viewport: viewport)
        return frame.objects.reduce(into: [:]) { anchors, part in
            let clip = frame.viewProjection * part.model.columns.3
            guard clip.w > 0 else { return }
            let x = Double(clip.x / clip.w)
            let y = Double(clip.y / clip.w)
            guard (-1...1).contains(x), (-1...1).contains(y) else { return }
            anchors[Int(part.id)] = CGPoint(x: (x + 1) * canvas.width / 2, y: (1 - y) * canvas.height / 2)
        }
    }

    /// Encodes into a BGRA8 render target on this renderer's queue. Supply nil for a transparent background.
    /// Encode and submit from one caller in order so each frame can reuse the intermediate textures.
    public func encode(at time: Double, into target: MTLTexture, on buffer: MTLCommandBuffer,
                       background: MTLClearColor? = nil) throws {
        guard time.isFinite, Float(time).isFinite else { throw StageError("3D time must be finite") }
        guard buffer.commandQueue === commandQueue, target.device === device,
              target.pixelFormat == .bgra8Unorm, target.textureType == .type2D, target.sampleCount == 1 else {
            throw StageError("The 3D stage needs a BGRA8 texture and its own command queue")
        }
        let localTime = max(0, Float(time))
        let opacity = StageTiming.opacity(at: localTime)
        guard target.width <= 4096, target.height <= 4096 else {
            throw StageError("3D render target exceeds the 4096-point supersampling limit")
        }
        func pass(into texture: MTLTexture, clear: MTLClearColor, write: (MTLRenderCommandEncoder) -> Void) throws {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = clear
            guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
                throw StageError("Could not composite 3D stage")
            }
            write(encoder)
            encoder.endEncoding()
        }
        let clear = background ?? MTLClearColor()
        guard localTime > StageTiming.advance else {
            try pass(into: target, clear: clear) { _ in }
            return
        }
        let viewport = StudioViewport(width: target.width * 2, height: target.height * 2)
        if sampleTarget?.width != viewport.width || sampleTarget?.height != viewport.height {
            sampleTarget = StudioTargets.texture(device, .bgra8Unorm, viewport.width, viewport.height)
        }
        guard let sampleTarget, let image = studio.render(stage, in: viewport, at: localTime, commandBuffer: buffer) else {
            throw StageError("Could not encode supersampled 3D passes")
        }
        try pass(into: sampleTarget, clear: clear) { studio.composite(image, opacity: opacity, on: $0) }
        try pass(into: target, clear: clear) { studio.resolve(sampleTarget, on: $0) }
    }

    /// Render offscreen on Metal. The background is an sRGB `#rrggbb`, or `transparent`.
    public func png(at time: Double, background: String) throws -> Data {
        let clearColor: MTLClearColor?
        if background.lowercased() == "transparent" {
            clearColor = nil
        } else {
            guard let rgb = StageMaterial.parseHex(background) else {
                throw StageError("3D background must be #rrggbb or transparent")
            }
            let color = StageMaterial.rgb(rgb)
            clearColor = MTLClearColor(red: Double(color.x), green: Double(color.y), blue: Double(color.z), alpha: 1)
        }

        let rowBytes = (width * 4 + 255) & ~255
        guard let target = StudioTargets.texture(device, .bgra8Unorm, width, height, read: false),
              let pixels = device.makeBuffer(length: rowBytes * height, options: .storageModeShared),
              let buffer = commandQueue.makeCommandBuffer() else { throw StageError("Could not allocate 3D snapshot") }
        try encode(at: time, into: target, on: buffer, background: clearColor)
        guard let blit = buffer.makeBlitCommandEncoder() else { throw StageError("Could not read back 3D snapshot") }
        blit.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: width, height: height, depth: 1), to: pixels, destinationOffset: 0,
                  destinationBytesPerRow: rowBytes, destinationBytesPerImage: rowBytes * height)
        blit.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }

        let bytes = Data(bytes: pixels.contents(), count: rowBytes * height)
        let layout = CGBitmapInfo.byteOrder32Little.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
        guard let provider = CGDataProvider(data: bytes as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: rowBytes, space: space, bitmapInfo: layout, provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw StageError("Could not encode 3D PNG")
        }
        return png
    }
}
