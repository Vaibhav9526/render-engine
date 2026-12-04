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
        var clear = MTLClearColor()
        var backdropTexture: MTLTexture?
        let backdrop: InkBackdrop
        if background == "transparent" {
            backdrop = InkBackdrop(luminance: 1)
        } else if let rgb = InkColor.parse(background), rgb.w == 1 {
            clear = MTLClearColor(red: Double(rgb.x), green: Double(rgb.y),
                                                                blue: Double(rgb.z), alpha: 1)
            backdrop = InkBackdrop(luminance: InkColor.luminance(rgb))
        } else {
            let url = URL(fileURLWithPath: background)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let sample = InkBackdrop(image: image) else {
                throw InkError("Background must be #rrggbb, transparent, or a readable image")
            }
            backdrop = sample
            backdropTexture = try MTKTextureLoader(device: device).newTexture(cgImage: image, options: [.SRGB: false])
        }
        try encodeFrame(at: time, into: target, on: buffer, backdrop: backdrop, color: clear, image: backdropTexture)

        let readback = try InkFrameReadback(copying: target, on: buffer)
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }
        let image = try readback.image()
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw InkError("Could not encode ink PNG")
        }
        return png
    }
}
