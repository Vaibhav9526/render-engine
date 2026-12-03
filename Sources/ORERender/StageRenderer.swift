import AppKit
import Metal
import OREScene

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

    public init(scene: StageScene, device: MTLDevice? = MTLCreateSystemDefaultDevice()) throws {
        let width = scene.width ?? 800
        let height = scene.height ?? 600
        guard (1...2048).contains(width), (1...2048).contains(height) else {
            throw StageError("3D canvas width and height must be within 1...2048")
        }
        guard let device, let commandQueue = device.makeCommandQueue() else { throw StageError("Metal is unavailable") }
        self.device = device
        self.commandQueue = commandQueue
        self.width = width
        self.height = height
        stage = try StudioStage(scene: scene, device: device)
        studio = try StudioRenderer(device: device)
        try studio.prepare(on: commandQueue)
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
        var image: StudioImage?
        if localTime > StageTiming.advance {
            let viewport = StudioViewport(width: target.width, height: target.height)
            image = studio.render(stage, in: viewport, at: localTime, commandBuffer: buffer)
            guard image != nil else { throw StageError("Could not encode 3D passes") }
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = background ?? MTLClearColor()
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw StageError("Could not composite 3D stage")
        }
        if let image { studio.composite(image, opacity: opacity, on: encoder) }
        encoder.endEncoding()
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

        // Render the same passes at 2× and resolve premultiplied pixels so
        // silhouettes, outlines and translucent parts are sampled together.
        let renderWidth = width * 2
        let renderHeight = height * 2
        let rowBytes = (renderWidth * 4 + 255) & ~255
        guard let target = StudioTargets.texture(device, .bgra8Unorm, renderWidth, renderHeight, read: false),
              let pixels = device.makeBuffer(length: rowBytes * renderHeight, options: .storageModeShared),
              let buffer = commandQueue.makeCommandBuffer() else { throw StageError("Could not allocate 3D snapshot") }
        try encode(at: time, into: target, on: buffer, background: clearColor)
        guard let blit = buffer.makeBlitCommandEncoder() else { throw StageError("Could not read back 3D snapshot") }
        blit.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: renderWidth, height: renderHeight, depth: 1), to: pixels, destinationOffset: 0,
                  destinationBytesPerRow: rowBytes, destinationBytesPerImage: rowBytes * renderHeight)
        blit.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }

        let source = pixels.contents().assumingMemoryBound(to: UInt8.self)
        var bytes = Data(count: width * height * 4)
        bytes.withUnsafeMutableBytes { raw in
            let destination = raw.bindMemory(to: UInt8.self)
            for y in 0..<height {
                let above = 2 * y * rowBytes
                let below = above + rowBytes
                for x in 0..<(width * 4) {
                    let first = (x / 4) * 8 + x % 4
                    let sum = UInt16(source[above + first]) + UInt16(source[above + first + 4])
                            + UInt16(source[below + first]) + UInt16(source[below + first + 4])
                    destination[y * width * 4 + x] = UInt8((sum + 2) / 4)
                }
            }
        }
        let layout = CGBitmapInfo.byteOrder32Little.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
        guard let provider = CGDataProvider(data: bytes as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: space, bitmapInfo: layout, provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw StageError("Could not encode 3D PNG")
        }
        return png
    }
}
