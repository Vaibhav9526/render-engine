import Foundation
import Metal
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum Snapshot {
    /// Render one frame offscreen at session time `time` and write a PNG. Used for tests and CI.
    public static func write(renderer: Renderer, size: Point, scale: Float, time: Double, background: RGBA?, to url: URL) throws {
        let w = Int(size.x * scale), h = Int(size.y * scale)
        try renderer.prepare(scale: scale)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        guard let tex = renderer.device.makeTexture(descriptor: desc) else { throw EngineError("no texture") }
        let bg = background.map { MTLClearColor(red: Double($0.r * $0.a), green: Double($0.g * $0.a), blue: Double($0.b * $0.a), alpha: Double($0.a)) }
            ?? MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let cb = renderer.encodeFrame(target: tex, viewSize: size, scale: scale, time: time, clear: bg) else {
            throw EngineError("encode failed")
        }
        cb.commit()
        cb.waitUntilCompleted()

        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw EngineError("png encode failed") }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw EngineError("png write failed") }
    }
}

public struct FrameStats {
    public var frames: Int
    public var cpuMillis: Double      // average time to encode a frame on the CPU
    public var gpuMillis: Double      // average GPU execution time
    public var worstGPUMillis: Double
    /// Frames the idle-skip would not have drawn at all.
    public var skipped: Int = 0
}

public enum Bench {
    /// Render `frames` frames spread over `[from, to]` and report average CPU encode and GPU times.
    public static func run(renderer: Renderer, size: Point, scale: Float, from: Double, to: Double, frames: Int) throws -> FrameStats {
        try renderer.prepare(scale: scale)
        let w = Int(size.x * scale), h = Int(size.y * scale)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.renderTarget]
        desc.storageMode = .private
        guard let tex = renderer.device.makeTexture(descriptor: desc) else { throw EngineError("no texture") }
        var cpu = 0.0, gpu = 0.0, worst = 0.0, skipped = 0, drawn = 0
        for n in 0..<frames {
            let t = from + (to - from) * Double(n) / Double(max(frames - 1, 1))
            if renderer.canSkipFrame(at: t, scale: scale) { skipped += 1; continue }
            drawn += 1
            let c0 = CFAbsoluteTimeGetCurrent()
            guard let cb = renderer.encodeFrame(target: tex, viewSize: size, scale: scale, time: t) else { throw EngineError("encode failed") }
            cpu += CFAbsoluteTimeGetCurrent() - c0
            cb.commit()
            cb.waitUntilCompleted()
            let g = (cb.gpuEndTime - cb.gpuStartTime) * 1000
            gpu += g
            worst = max(worst, g)
        }
        let d = Double(max(drawn, 1))
        return FrameStats(frames: frames, cpuMillis: cpu / d * 1000, gpuMillis: gpu / d, worstGPUMillis: worst, skipped: skipped)
    }
}
