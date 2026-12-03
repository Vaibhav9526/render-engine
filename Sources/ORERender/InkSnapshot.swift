import AppKit
import ImageIO
import Metal
import MetalKit

extension InkRenderer {
    /// Background is an sRGB `#rrggbb`, `transparent`, or the path of an image.
    public func png(at time: Double, background: String) throws -> Data {
        guard time.isFinite else { throw InkError("Snapshot time must be finite") }
        let width = Int(canvas.x), height = Int(canvas.y)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width,
                                                                   height: height, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let target = device.makeTexture(descriptor: descriptor), let buffer = commandQueue.makeCommandBuffer() else {
            throw InkError("Could not allocate snapshot")
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store

        var backdropTexture: MTLTexture?
        let backdrop: InkBackdrop
        if background == "transparent" {
            pass.colorAttachments[0].clearColor = MTLClearColor()
            backdrop = InkBackdrop(luminance: 1)
        } else if let rgb = InkColor.parse(background), rgb.w == 1 {
            pass.colorAttachments[0].clearColor = MTLClearColor(red: Double(rgb.x), green: Double(rgb.y),
                                                                blue: Double(rgb.z), alpha: 1)
            backdrop = InkBackdrop(luminance: InkColor.luminance(rgb))
        } else {
            let url = URL(fileURLWithPath: background)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let sample = InkBackdrop(image: image) else {
                throw InkError("Background must be #rrggbb, transparent, or a readable image")
            }
            pass.colorAttachments[0].clearColor = MTLClearColor()
            backdrop = sample
            backdropTexture = try MTKTextureLoader(device: device).newTexture(cgImage: image, options: [.SRGB: false])
        }
        var stageTexture: MTLTexture?
        var projections: [Int: CGPoint]?
        let sheet = snapshotStageRect ?? CGRect(x: 0, y: 0, width: width, height: height)
        if let scene = snapshotStage {
            let stage = try StageRenderer(scene: scene, device: device)
            let localTime = max(0, time - snapshotStageStart)
            let stageDescriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: Int(sheet.width) * 2, height: Int(sheet.height) * 2, mipmapped: false)
            stageDescriptor.storageMode = .private
            stageDescriptor.usage = [.renderTarget, .shaderRead]
            guard let texture = device.makeTexture(descriptor: stageDescriptor),
                  let stageBuffer = stage.commandQueue.makeCommandBuffer() else { throw InkError("Could not allocate 3D layer") }
            // A sheet has a white background; the full-canvas stage stays transparent.
            let white = snapshotStageRect == nil ? nil : MTLClearColor(red: 1, green: 1, blue: 1, alpha: 1)
            try stage.encode(at: localTime, into: texture, on: stageBuffer, background: white)
            stageBuffer.commit()
            stageBuffer.waitUntilCompleted()
            if let error = stageBuffer.error { throw error }
            stageTexture = texture
            projections = stage.projectedParts(at: localTime, canvas: sheet.size)
                .mapValues { CGPoint(x: $0.x + sheet.minX, y: $0.y + sheet.minY) }
        }
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { throw InkError("Could not draw ink") }
        if let backdropTexture { drawBackdrop(backdropTexture, on: encoder) }
        if let stageTexture {
            drawLayers(.cards, at: time, on: encoder, backdrop: backdrop)
            drawImage(stageTexture, in: sheet, on: encoder)
            drawLayers(.content, at: time, on: encoder, backdrop: backdrop, projectedParts: projections)
        } else {
            encode(at: time, on: encoder, backdrop: backdrop)
        }
        encoder.endEncoding()

        let row = (width * 4 + 255) & ~255
        guard let pixels = device.makeBuffer(length: row * height, options: .storageModeShared),
              let blit = buffer.makeBlitCommandEncoder() else { throw InkError("Could not read back ink snapshot") }
        blit.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: pixels, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * height)
        blit.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }

        let layout = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
        let bytes = Data(bytes: pixels.contents(), count: row * height)
        guard let provider = CGDataProvider(data: bytes as CFData),
              let colors = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: row, space: colors, bitmapInfo: layout, provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw InkError("Could not encode ink PNG")
        }
        return png
    }
}
